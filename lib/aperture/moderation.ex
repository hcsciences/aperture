defmodule Aperture.Moderation do
  @moduledoc """
  Reports and what admins do about them.

  Anyone can report a post, comment, story, message or account they can see.
  Every admin gets a notification, and the report waits in the admin's
  Reports queue until someone dismisses it, removes the content, or suspends
  the account behind it. Acting on one report settles every open report about
  the same thing. The reporter's name is never shown to the person reported.
  """
  import Ecto.Query

  alias Aperture.{Accounts, Audit, Messaging, Notifications, Posts, Repo, Stories}
  alias Aperture.Accounts.User
  alias Aperture.Moderation.Report

  @excerpt_length 500

  @doc """
  Files a report from `reporter`. `attrs` has `subject_type`, `subject_id`,
  `reason` and optional `details`. Reporting the same thing again while the
  first report is still open updates it rather than adding another.
  """
  def report(%User{} = reporter, attrs) do
    changeset = Report.changeset(%Report{}, attrs)

    with {:ok, report} <- Ecto.Changeset.apply_action(changeset, :insert),
         {:ok, owner_id, excerpt} <- subject(reporter, report.subject_type, report.subject_id) do
      if owner_id == reporter.id,
        do: {:error, "You can't report your own #{noun(report.subject_type)}."},
        else: file(reporter, report, owner_id, excerpt)
    else
      {:error, %Ecto.Changeset{} = cs} -> {:error, cs}
      _ -> {:error, :not_found}
    end
  end

  defp file(reporter, report, owner_id, excerpt) do
    row = %Report{
      reporter_id: reporter.id,
      subject_user_id: owner_id,
      subject_type: report.subject_type,
      subject_id: report.subject_id,
      reason: report.reason,
      details: report.details,
      excerpt: excerpt && String.slice(excerpt, 0, @excerpt_length)
    }

    result =
      Repo.insert(row,
        on_conflict: {:replace, [:reason, :details, :excerpt, :updated_at]},
        conflict_target:
          {:unsafe_fragment, "(reporter_id, subject_type, subject_id) WHERE status = 'open'"},
        returning: true
      )

    with {:ok, saved} <- result do
      notify_admins(reporter, saved)
      {:ok, saved}
    end
  end

  # The account responsible for a subject the reporter can see, and what it says.
  defp subject(viewer, "post", id) do
    with {:ok, post} <- Posts.get_visible_post(viewer, id), do: {:ok, post.user_id, post.caption}
  end

  defp subject(viewer, "comment", id) do
    with %{} = comment <- Posts.get_comment(id),
         comment = Repo.preload(comment, :post),
         true <- Posts.can_view_post?(viewer, comment.post) do
      {:ok, comment.user_id, comment.body}
    else
      _ -> {:error, :not_found}
    end
  end

  defp subject(viewer, "story", id) do
    with %{} = story <- Stories.get_story(id),
         true <- Stories.can_view_story?(viewer, story) do
      {:ok, story.user_id, story.caption}
    else
      _ -> {:error, :not_found}
    end
  end

  defp subject(viewer, "message", id) do
    with %{} = msg <- Messaging.get_message(id),
         {:ok, _} <- Messaging.get_conversation(viewer, msg.conversation_id) do
      {:ok, msg.sender_id, msg.body}
    else
      _ -> {:error, :not_found}
    end
  end

  defp subject(viewer, "user", id) do
    case Repo.get(User, id) do
      %User{suspended_at: nil} = user ->
        if Aperture.Social.blocking?(user, viewer),
          do: {:error, :not_found},
          else: {:ok, user.id, user.bio}

      _ ->
        {:error, :not_found}
    end
  end

  defp subject(_, _, _), do: {:error, :not_found}

  defp noun("user"), do: "account"
  defp noun(type), do: type

  defp notify_admins(reporter, %Report{} = report) do
    attrs =
      case report.subject_type do
        "post" -> %{post_id: report.subject_id}
        "story" -> %{story_id: report.subject_id}
        _ -> %{}
      end

    from(u in User, where: u.role == "admin" and is_nil(u.suspended_at), select: u.id)
    |> Repo.all()
    |> Enum.each(&Notifications.notify(&1, reporter.id, "report", attrs))
  end

  ## Admin queue

  @doc """
  Open reports, one entry per reported thing, most recent first. Each entry
  has the reports about it, the account responsible and a fresh look at the
  content (nil when it's already gone).
  """
  def list_open(actor) do
    case Accounts.current_admin(actor) do
      nil ->
        []

      _admin ->
        from(r in Report,
          where: r.status == "open",
          order_by: [desc: r.inserted_at],
          preload: [:reporter, :subject_user]
        )
        |> Repo.all()
        |> Enum.group_by(&{&1.subject_type, &1.subject_id})
        |> Enum.map(fn {{type, id}, reports} ->
          %{
            key: "#{type}-#{id}",
            subject_type: type,
            subject_id: id,
            subject_user: hd(reports).subject_user,
            reports: reports,
            latest_at: hd(reports).inserted_at,
            content: current_content(type, id)
          }
        end)
        |> Enum.sort_by(& &1.latest_at, {:desc, DateTime})
    end
  end

  @doc "How many things are waiting for review."
  def open_count do
    from(r in Report,
      where: r.status == "open",
      select: count(fragment("DISTINCT ? || '-' || ?", r.subject_type, r.subject_id))
    )
    |> Repo.one()
  end

  defp current_content("post", id), do: Posts.get_post(id)
  defp current_content("comment", id), do: Posts.get_comment(id)
  defp current_content("story", id), do: Stories.get_story(id)
  defp current_content("message", id), do: Messaging.get_message(id)
  defp current_content("user", id), do: Repo.get(User, id)

  @doc """
  Settles the open reports about one thing. `action` is `"dismiss"`,
  `"remove"` (delete the content) or `"suspend"` (suspend the account behind
  it, which also settles every other open report about that account).
  """
  def resolve(actor, subject_type, subject_id, action)
      when action in ~w(dismiss remove suspend) do
    with %User{} = admin <- Accounts.current_admin(actor) || {:error, :forbidden},
         [%Report{} = first | _] <- open_reports(subject_type, subject_id) do
      do_resolve(admin, first, action)
    else
      [] -> {:error, :not_found}
      error -> error
    end
  end

  def resolve(_, _, _, _), do: {:error, :forbidden}

  defp open_reports(type, id) do
    Repo.all(
      from r in Report,
        where: r.status == "open" and r.subject_type == ^type and r.subject_id == ^id,
        preload: :subject_user
    )
  end

  defp do_resolve(admin, report, "dismiss") do
    close(admin, report, "dismissed")
  end

  defp do_resolve(admin, %Report{subject_type: "user"} = report, "remove"),
    do: do_resolve(admin, report, "suspend")

  defp do_resolve(admin, report, "remove") do
    with :ok <- remove_content(report.subject_type, report.subject_id) do
      Audit.security(admin, "content_removed",
        target_type: report.subject_type,
        target_id: report.subject_id,
        metadata: %{owner: report.subject_user_id}
      )

      close(admin, report, "removed")
    end
  end

  defp do_resolve(admin, report, "suspend") do
    with {:ok, _} <- Accounts.suspend_user(admin, report.subject_user) do
      now = DateTime.utc_now(:second)

      from(r in Report,
        where: r.status == "open" and r.subject_user_id == ^report.subject_user_id
      )
      |> Repo.update_all(
        set: [
          status: "resolved",
          resolution: "suspended",
          resolved_by_id: admin.id,
          resolved_at: now,
          updated_at: now
        ]
      )

      :ok
    end
  end

  defp close(admin, report, resolution) do
    now = DateTime.utc_now(:second)

    from(r in Report,
      where:
        r.status == "open" and r.subject_type == ^report.subject_type and
          r.subject_id == ^report.subject_id
    )
    |> Repo.update_all(
      set: [
        status: "resolved",
        resolution: resolution,
        resolved_by_id: admin.id,
        resolved_at: now,
        updated_at: now
      ]
    )

    :ok
  end

  # Deletes as the owner would, so counts, files and live pages stay right.
  # Content that's already gone counts as removed.
  defp remove_content(type, id) do
    case {type, current_content(type, id)} do
      {_, nil} -> :ok
      {"post", post} -> ok(Posts.delete_post(%User{id: post.user_id}, post))
      {"comment", c} -> ok(Posts.delete_comment(%User{id: c.user_id}, c))
      {"story", s} -> ok(Stories.delete_story(%User{id: s.user_id}, s))
      {"message", m} -> ok(Messaging.unsend_message(%User{id: m.sender_id}, m))
    end
  end

  defp ok({:ok, _}), do: :ok
  defp ok(error), do: error

  @doc """
  Whether an admin may open a media file because it's in something reported
  and still waiting for review: an admin has to see what was reported, even on
  a private account or in a conversation they're not part of.
  """
  def admin_may_view_asset?(%User{role: "admin"}, asset) do
    subjects =
      [
        asset.post_id && {"post", asset.post_id},
        asset.story_id && {"story", asset.story_id}
      ]
      |> Enum.reject(&is_nil/1)

    message_ids =
      Repo.all(from m in Aperture.Messaging.Message, where: m.media_id == ^asset.id, select: m.id)

    Enum.any?(subjects, fn {type, id} -> open_report?(type, id) end) or
      Enum.any?(message_ids, &open_report?("message", &1))
  end

  def admin_may_view_asset?(_, _), do: false

  defp open_report?(type, id) do
    Repo.exists?(
      from r in Report,
        where: r.status == "open" and r.subject_type == ^type and r.subject_id == ^id
    )
  end
end
