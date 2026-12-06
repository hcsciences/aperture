defmodule Aperture.Stories do
  @moduledoc """
  Stories and highlights.

  A story is visible for 24 hours starting at its `display_at`, which creators
  may choose (schedule a story for later, or backdate it straight into the
  archive for use in highlights). Stories can be shared with everyone or only
  with close friends. Expired stories remain in the creator's archive and can
  be collected into highlights shown on the profile.
  """

  import Ecto.Query, warn: false

  alias Aperture.Repo
  alias Aperture.Accounts.User
  alias Aperture.Media
  alias Aperture.Stories.{Story, StoryView, Highlight, HighlightItem}
  alias Aperture.{Social, Notifications, Messaging}

  @preloads [:user, :media]

  ## ── Creating ─────────────────────────────────────────────────────────

  @doc """
  Creates a story from one uploaded media item.

  `attrs`: `media_id` (required), `caption`, `link_url`, `audience`
  (`everyone` | `close_friends`), `display_at`.
  """
  def create_story(%User{} = user, attrs) do
    attrs = attrs |> Aperture.Posts.normalize_keys() |> Aperture.Posts.parse_display_at()

    with {:ok, [asset]} <- Media.get_unattached_assets(user, List.wrap(attrs["media_id"] || [])) do
      Repo.transact(fn ->
        with {:ok, story} <- %Story{user_id: user.id} |> Story.changeset(attrs) |> Repo.insert() do
          asset |> Ecto.Changeset.change(story_id: story.id) |> Repo.update!()
          {:ok, story}
        end
      end)
      |> case do
        {:ok, story} ->
          story = get_story!(story.id)
          Phoenix.PubSub.broadcast(Aperture.PubSub, "stories", {:story_created, story.user_id})
          {:ok, story}

        error ->
          error
      end
    else
      {:ok, _} -> {:error, "a story needs exactly one media item"}
      {:error, :media_not_found} -> {:error, "media not found (upload it first and pass its id)"}
    end
  end

  def update_story(%User{id: uid}, %Story{user_id: uid} = story, attrs) do
    attrs = attrs |> Aperture.Posts.normalize_keys() |> Aperture.Posts.parse_display_at()

    story
    |> Story.changeset(attrs)
    |> Repo.update()
    |> then(fn
      {:ok, s} -> {:ok, get_story!(s.id)}
      e -> e
    end)
  end

  def update_story(_, _, _), do: {:error, :forbidden}

  def delete_story(%User{id: uid}, %Story{user_id: uid} = story) do
    story = Repo.preload(story, :media)

    # The database deletes the media row with the story (on delete cascade); only the files
    # are left to remove. Deleting the row again here raised a stale-entry error.
    with {:ok, _} <- Repo.delete(story) do
      if story.media, do: Media.delete_files(story.media)
      {:ok, story}
    end
  end

  def delete_story(_, _), do: {:error, :forbidden}

  ## ── Reading ──────────────────────────────────────────────────────────

  def get_story!(id), do: Story |> Repo.get!(id) |> Repo.preload(@preloads)
  def get_story(id), do: Story |> Repo.get(id) |> then(&(&1 && Repo.preload(&1, @preloads)))

  def get_own_story(%User{id: uid}, id) do
    case Repo.get_by(Story, id: id, user_id: uid) do
      nil -> {:error, :not_found}
      s -> {:ok, Repo.preload(s, @preloads)}
    end
  end

  defp active_query(now \\ DateTime.utc_now()) do
    from s in Story,
      as: :story,
      join: a in assoc(s, :user),
      as: :author,
      where: s.display_at <= ^now and s.expires_at > ^now and is_nil(a.suspended_at)
  end

  # Close-friends stories are only visible to the owner and their close friends.
  defp audience_filter(query, nil), do: where(query, [story: s], s.audience == "everyone")

  defp audience_filter(query, %User{id: vid}) do
    cf_owner_ids =
      from(c in Aperture.Social.CloseFriend, where: c.friend_id == ^vid, select: c.user_id)

    where(
      query,
      [story: s],
      s.audience == "everyone" or s.user_id == ^vid or s.user_id in subquery(cf_owner_ids)
    )
  end

  @doc """
  The stories tray: one entry per account with active stories the viewer can
  see (followed accounts plus the viewer). Own stories first, then accounts with
  unseen stories, then the most recent.
  """
  def tray(%User{id: vid} = viewer) do
    following = Social.following_ids_query(vid)
    muted = Social.muted_ids_query(vid, :stories)

    stories =
      active_query()
      |> where([story: s], s.user_id == ^vid or s.user_id in subquery(following))
      |> where([story: s], s.user_id not in subquery(muted))
      |> audience_filter(viewer)
      |> order_by([story: s], asc: s.display_at)
      |> preload([author: a], user: a)
      |> select([story: s], s)
      |> Repo.all()

    seen = seen_ids(viewer, Enum.map(stories, & &1.id))

    stories
    |> Enum.group_by(& &1.user_id)
    |> Enum.map(fn {_uid, list} ->
      user = hd(list).user
      unseen = Enum.count(list, &(not MapSet.member?(seen, &1.id)))
      latest = list |> List.last() |> Map.fetch!(:display_at)
      close_friends? = Enum.any?(list, &(&1.audience == "close_friends"))

      %{
        user: user,
        count: length(list),
        unseen: unseen,
        latest_at: latest,
        close_friends: close_friends?
      }
    end)
    |> Enum.sort_by(fn e ->
      {e.user.id != vid, e.unseen == 0, -DateTime.to_unix(e.latest_at, :microsecond)}
    end)
  end

  @doc """
  Whether `viewer` (may be nil) may see `story`: the owner always; others when
  they can see the owner's content, the audience includes them, and the story is
  live or saved in a highlight. Scheduled and expired, unhighlighted stories are
  the owner's alone.
  """
  def can_view_story?(viewer, %Story{} = story) do
    story = Repo.preload(story, :user)
    now = DateTime.utc_now()

    cond do
      viewer && viewer.id == story.user_id ->
        true

      not Social.can_view_content?(viewer, story.user) ->
        false

      story.audience == "close_friends" and not Social.close_friend?(story.user, viewer) ->
        false

      DateTime.compare(story.display_at, now) == :gt ->
        false

      DateTime.compare(story.expires_at, now) == :gt ->
        true

      true ->
        Repo.exists?(from(i in Aperture.Stories.HighlightItem, where: i.story_id == ^story.id))
    end
  end

  @doc "Active stories of `owner` visible to `viewer`, oldest first."
  def list_active_stories(viewer, %User{} = owner) do
    if Social.can_view_content?(viewer, owner) do
      stories =
        active_query()
        |> where([story: s], s.user_id == ^owner.id)
        |> audience_filter(viewer)
        |> order_by([story: s], asc: s.display_at, asc: s.id)
        |> Repo.all()
        |> Repo.preload(@preloads)

      mark_seen(stories, viewer)
    else
      []
    end
  end

  def has_active_stories?(viewer, %User{} = owner) do
    Social.can_view_content?(viewer, owner) and
      active_query()
      |> where([story: s], s.user_id == ^owner.id)
      |> audience_filter(viewer)
      |> Repo.exists?()
  end

  @doc "Whether all of `owner`'s visible active stories were seen by the viewer."
  def all_seen?(nil, _owner), do: false

  def all_seen?(%User{} = viewer, %User{} = owner) do
    ids =
      active_query()
      |> where([story: s], s.user_id == ^owner.id)
      |> audience_filter(viewer)
      |> select([story: s], s.id)
      |> Repo.all()

    ids != [] and MapSet.size(seen_ids(viewer, ids)) == length(ids)
  end

  @doc "The creator's full story archive (every story ever posted), newest first."
  def list_archive(%User{id: uid}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    from(s in Story,
      where: s.user_id == ^uid,
      order_by: [desc: s.display_at, desc: s.id],
      limit: ^limit
    )
    |> Repo.all()
    |> Repo.preload(@preloads)
  end

  def list_scheduled_stories(%User{id: uid}) do
    now = DateTime.utc_now()

    from(s in Story,
      where: s.user_id == ^uid and s.display_at > ^now,
      order_by: [asc: s.display_at]
    )
    |> Repo.all()
    |> Repo.preload(@preloads)
  end

  defp seen_ids(nil, _), do: MapSet.new()
  defp seen_ids(_, []), do: MapSet.new()

  defp seen_ids(%User{id: vid}, ids) do
    from(v in StoryView, where: v.viewer_id == ^vid and v.story_id in ^ids, select: v.story_id)
    |> Repo.all()
    |> MapSet.new()
  end

  defp mark_seen(stories, viewer) do
    seen = seen_ids(viewer, Enum.map(stories, & &1.id))
    Enum.map(stories, &%{&1 | viewed_by_viewer: MapSet.member?(seen, &1.id)})
  end

  ## ── Views & reactions ────────────────────────────────────────────────

  @doc "Records that `viewer` saw `story` (owners don't count)."
  def mark_viewed(%User{id: uid}, %Story{user_id: uid}), do: :ok

  def mark_viewed(%User{} = viewer, %Story{} = story) do
    case Repo.insert(%StoryView{story_id: story.id, viewer_id: viewer.id},
           on_conflict: :nothing,
           conflict_target: [:story_id, :viewer_id]
         ) do
      {:ok, %StoryView{id: id}} when not is_nil(id) ->
        from(s in Story, where: s.id == ^story.id) |> Repo.update_all(inc: [views_count: 1])
        :ok

      _ ->
        :ok
    end
  end

  def list_viewers(%User{id: uid}, %Story{user_id: uid} = story) do
    from(v in StoryView,
      where: v.story_id == ^story.id,
      order_by: [desc: v.inserted_at],
      preload: :viewer
    )
    |> Repo.all()
  end

  def list_viewers(_, _), do: []

  @doc "Reacts to a story with an emoji; delivered to the owner as a DM, like Instagram."
  def react(%User{} = viewer, %Story{} = story, emoji) when is_binary(emoji) do
    emoji = String.slice(emoji, 0, 8)
    mark_viewed(viewer, story)

    from(v in StoryView, where: v.story_id == ^story.id and v.viewer_id == ^viewer.id)
    |> Repo.update_all(set: [reaction: emoji, updated_at: DateTime.utc_now()])

    Notifications.notify(story.user_id, viewer.id, "story_reaction", %{story_id: story.id})
    reply(viewer, story, emoji)
  end

  @doc "Replies to a story via direct message."
  def reply(%User{} = viewer, %Story{} = story, text) do
    story = Repo.preload(story, :user)

    if viewer.id == story.user_id do
      {:error, "you can't reply to your own story"}
    else
      with {:ok, convo} <- Messaging.get_or_create_direct(viewer, story.user) do
        Messaging.send_message(viewer, convo, %{"body" => text, "story_id" => story.id})
      end
    end
  end

  ## ── Highlights ───────────────────────────────────────────────────────

  @doc "Creates a highlight from stories in your archive."
  def create_highlight(%User{} = user, attrs) do
    attrs = Aperture.Posts.normalize_keys(attrs)
    story_ids = List.wrap(attrs["story_ids"] || [])

    with {:ok, stories} <- own_stories(user, story_ids) do
      Repo.transact(fn ->
        position = Repo.aggregate(from(h in Highlight, where: h.user_id == ^user.id), :count)

        with {:ok, h} <-
               %Highlight{user_id: user.id, position: position}
               |> Highlight.changeset(Map.delete(attrs, "position"))
               |> Ecto.Changeset.put_change(
                 :cover_media_id,
                 cover_for(attrs["cover_media_id"], stories)
               )
               |> Repo.insert() do
          insert_items(h, stories, 0)
          {:ok, h}
        end
      end)
      |> case do
        {:ok, h} -> {:ok, get_highlight!(h.id)}
        e -> e
      end
    end
  end

  @doc "Updates title/cover, and adds or removes stories (`add_story_ids`, `remove_story_ids`)."
  def update_highlight(%User{id: uid} = user, %Highlight{user_id: uid} = h, attrs) do
    attrs = Aperture.Posts.normalize_keys(attrs)

    with {:ok, to_add} <- own_stories(user, List.wrap(attrs["add_story_ids"] || [])) do
      Repo.transact(fn ->
        cs = Highlight.changeset(h, attrs)

        cs =
          if Map.has_key?(attrs, "cover_media_id") do
            current = h |> Repo.preload(items: [story: :media]) |> Map.fetch!(:items)
            stories = Enum.map(current, & &1.story) ++ to_add

            Ecto.Changeset.put_change(
              cs,
              :cover_media_id,
              cover_for(attrs["cover_media_id"], stories)
            )
          else
            cs
          end

        with {:ok, h} <- Repo.update(cs) do
          remove = List.wrap(attrs["remove_story_ids"] || []) |> Enum.map(&to_int/1)

          if remove != [],
            do:
              Repo.delete_all(
                from i in HighlightItem, where: i.highlight_id == ^h.id and i.story_id in ^remove
              )

          max_pos =
            Repo.one(
              from i in HighlightItem, where: i.highlight_id == ^h.id, select: max(i.position)
            ) || -1

          insert_items(h, to_add, max_pos + 1)
          {:ok, h}
        end
      end)
      |> case do
        {:ok, h} -> {:ok, get_highlight!(h.id)}
        e -> e
      end
    end
  end

  def update_highlight(_, _, _), do: {:error, :forbidden}

  def delete_highlight(%User{id: uid}, %Highlight{user_id: uid} = h), do: Repo.delete(h)
  def delete_highlight(_, _), do: {:error, :forbidden}

  def get_highlight!(id) do
    Highlight
    |> Repo.get!(id)
    |> Repo.preload([:user, :cover_media, items: [story: @preloads]])
  end

  def get_own_highlight(%User{id: uid}, id) do
    case Repo.get_by(Highlight, id: id, user_id: uid) do
      nil -> {:error, :not_found}
      h -> {:ok, get_highlight!(h.id)}
    end
  end

  @doc "Highlights on `owner`'s profile as seen by `viewer`."
  def list_highlights(viewer, %User{} = owner) do
    if Social.can_view_content?(viewer, owner) do
      cf? = viewer && (viewer.id == owner.id or Social.close_friend?(owner, viewer))

      from(h in Highlight, where: h.user_id == ^owner.id, order_by: [asc: h.position, asc: h.id])
      |> Repo.all()
      |> Repo.preload([:cover_media, items: [story: @preloads]])
      |> Enum.map(&visible_items(&1, cf?))
      |> Enum.reject(&(&1.items == []))
    else
      []
    end
  end

  @doc "A highlight with its stories, if visible to `viewer`."
  def get_visible_highlight(viewer, id) do
    with %Highlight{} = h <- Repo.get(Highlight, id),
         h = get_highlight!(h.id),
         true <- Social.can_view_content?(viewer, h.user) do
      cf? = viewer && (viewer.id == h.user_id or Social.close_friend?(h.user, viewer))
      {:ok, visible_items(h, cf?)}
    else
      _ -> {:error, :not_found}
    end
  end

  # Keeps the stories the viewer may see. A chosen cover is always one of the
  # highlight's own stories; if the viewer can't see that story, the cover
  # falls back to the first story they can see.
  defp visible_items(%Highlight{} = h, cf?) do
    items = Enum.filter(h.items, &(cf? || &1.story.audience == "everyone"))
    visible_media = MapSet.new(items, &(&1.story.media && &1.story.media.id))

    cover =
      if h.cover_media && MapSet.member?(visible_media, h.cover_media.id),
        do: h.cover_media,
        else: nil

    %{h | items: items, cover_media: cover}
  end

  def highlight_cover(%Highlight{cover_media: %Media.Asset{} = m}), do: m

  def highlight_cover(%Highlight{items: [%{story: %{media: m}} | _]}), do: m
  def highlight_cover(_), do: nil

  defp own_stories(_user, []), do: {:ok, []}

  defp own_stories(%User{id: uid}, ids) do
    ids = Enum.map(ids, &to_int/1)

    found =
      from(s in Story, where: s.user_id == ^uid and s.id in ^ids)
      |> Repo.all()
      |> Repo.preload(:media)
      |> Map.new(&{&1.id, &1})

    if Enum.all?(ids, &Map.has_key?(found, &1)),
      do: {:ok, Enum.map(ids, &found[&1])},
      else: {:error, "one or more stories were not found in your archive"}
  end

  defp insert_items(h, stories, start) do
    now = DateTime.utc_now()

    rows =
      stories
      |> Enum.with_index(start)
      |> Enum.map(fn {s, i} ->
        %{highlight_id: h.id, story_id: s.id, position: i, inserted_at: now}
      end)

    Repo.insert_all(HighlightItem, rows, on_conflict: :nothing)
  end

  # A cover must be the media of one of the highlight's stories, so choosing a
  # cover can never publish a photo from somewhere else (a message, a draft).
  # With no choice, the cover is the first story the viewer can see.
  defp cover_for(nil, _stories), do: nil
  defp cover_for("", _stories), do: nil

  defp cover_for(id, stories) do
    id = if is_binary(id), do: String.to_integer(id), else: id
    if Enum.any?(stories, &(&1.media && &1.media.id == id)), do: id, else: nil
  rescue
    ArgumentError -> nil
  end

  defp to_int(i) when is_integer(i), do: i
  defp to_int(s) when is_binary(s), do: String.to_integer(s)
end
