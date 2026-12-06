defmodule Aperture.Social do
  @moduledoc """
  The social graph: follows (and follow requests for private accounts), blocks,
  mutes and close friends, plus the visibility rules every content query uses.
  """

  import Ecto.Query, warn: false

  alias Aperture.Repo
  alias Aperture.Accounts.User
  alias Aperture.Social.{Follow, Block, Mute, CloseFriend}
  alias Aperture.Notifications

  ## Follows

  @doc """
  Follows `target`. Public accounts are followed immediately; private accounts
  receive a follow request. Returns `{:ok, %Follow{}}` with status
  `"accepted"` or `"pending"`.
  """
  def follow(%User{id: id}, %User{id: id}), do: {:error, :cannot_follow_self}

  def follow(%User{} = user, %User{} = target) do
    cond do
      blocked_between?(user.id, target.id) ->
        {:error, :blocked}

      existing = get_follow(user.id, target.id) ->
        {:ok, existing}

      true ->
        status = if target.is_private, do: "pending", else: "accepted"

        Repo.transact(fn ->
          with {:ok, follow} <-
                 %Follow{follower_id: user.id, followee_id: target.id, status: status}
                 |> Repo.insert(on_conflict: :nothing) do
            if status == "accepted", do: bump_follow_counts(user.id, target.id, 1)
            {:ok, follow}
          end
        end)
        |> tap(fn
          {:ok, %Follow{status: "accepted"}} ->
            Notifications.notify(target.id, user.id, "follow")

          {:ok, %Follow{status: "pending"}} ->
            Notifications.notify(target.id, user.id, "follow_request")

          _ ->
            :ok
        end)
    end
  end

  @doc "Unfollows, or cancels a pending follow request."
  def unfollow(%User{} = user, %User{} = target) do
    case get_follow(user.id, target.id) do
      nil ->
        {:ok, nil}

      %Follow{status: status} = follow ->
        Repo.transact(fn ->
          Repo.delete!(follow)
          if status == "accepted", do: bump_follow_counts(user.id, target.id, -1)
          {:ok, follow}
        end)
        |> tap(fn _ ->
          Notifications.retract(target.id, user.id, ["follow", "follow_request"])
        end)
    end
  end

  @doc "Removes a follower from your followers."
  def remove_follower(%User{} = user, %User{} = follower), do: unfollow(follower, user)

  def accept_request(%User{} = user, %User{} = requester) do
    case get_follow(requester.id, user.id) do
      %Follow{status: "pending"} = follow ->
        Repo.transact(fn ->
          follow = follow |> Ecto.Changeset.change(status: "accepted") |> Repo.update!()
          bump_follow_counts(requester.id, user.id, 1)
          {:ok, follow}
        end)
        |> tap(fn
          {:ok, _} ->
            Notifications.retract(user.id, requester.id, ["follow_request"])
            Notifications.notify(requester.id, user.id, "follow_accept")

          _ ->
            :ok
        end)

      %Follow{} = follow ->
        {:ok, follow}

      nil ->
        {:error, :not_found}
    end
  end

  def decline_request(%User{} = user, %User{} = requester) do
    case get_follow(requester.id, user.id) do
      %Follow{status: "pending"} = follow ->
        Repo.delete!(follow)
        Notifications.retract(user.id, requester.id, ["follow_request"])
        {:ok, follow}

      _ ->
        {:error, :not_found}
    end
  end

  @doc false
  def accept_all_requests(%User{} = user) do
    from(f in Follow,
      where: f.followee_id == ^user.id and f.status == "pending",
      preload: :follower
    )
    |> Repo.all()
    |> Enum.each(&accept_request(user, &1.follower))
  end

  def get_follow(follower_id, followee_id),
    do: Repo.get_by(Follow, follower_id: follower_id, followee_id: followee_id)

  @doc "`:following`, `:requested`, or `:none` for user → target."
  def follow_status(nil, _target), do: :none
  def follow_status(%User{id: id}, %User{id: id}), do: :self

  def follow_status(%User{} = user, %User{} = target) do
    case get_follow(user.id, target.id) do
      %Follow{status: "accepted"} -> :following
      %Follow{status: "pending"} -> :requested
      nil -> :none
    end
  end

  def following?(nil, _), do: false

  def following?(%User{id: uid}, %User{id: tid}) do
    Repo.exists?(
      from f in Follow,
        where: f.follower_id == ^uid and f.followee_id == ^tid and f.status == "accepted"
    )
  end

  def follows_you?(%User{} = viewer, %User{} = other), do: following?(other, viewer)

  @doc "Whether `user` follows `target` and marked them a favorite."
  def favorite?(%User{id: uid}, %User{id: tid}) do
    Repo.exists?(
      from f in Follow,
        where:
          f.follower_id == ^uid and f.followee_id == ^tid and f.status == "accepted" and
            f.favorite
    )
  end

  def toggle_favorite(%User{} = user, %User{} = target) do
    case get_follow(user.id, target.id) do
      %Follow{status: "accepted"} = f ->
        f |> Ecto.Changeset.change(favorite: !f.favorite) |> Repo.update()

      _ ->
        {:error, :not_following}
    end
  end

  def list_followers(%User{id: id}, opts \\ []) do
    from(u in User,
      join: f in Follow,
      on: f.follower_id == u.id,
      where: f.followee_id == ^id and f.status == "accepted",
      order_by: [desc: f.inserted_at]
    )
    |> paginate(opts)
    |> Repo.all()
  end

  def list_following(%User{id: id}, opts \\ []) do
    from(u in User,
      join: f in Follow,
      on: f.followee_id == u.id,
      where: f.follower_id == ^id and f.status == "accepted",
      order_by: [desc: f.inserted_at]
    )
    |> paginate(opts)
    |> Repo.all()
  end

  def list_follow_requests(%User{id: id}) do
    from(u in User,
      join: f in Follow,
      on: f.follower_id == u.id,
      where: f.followee_id == ^id and f.status == "pending",
      order_by: [desc: f.inserted_at]
    )
    |> Repo.all()
  end

  def pending_requests_count(%User{id: id}) do
    Repo.aggregate(
      from(f in Follow, where: f.followee_id == ^id and f.status == "pending"),
      :count
    )
  end

  @doc "IDs of accounts `user` follows (accepted)."
  def following_ids_query(user_id) do
    from f in Follow,
      where: f.follower_id == ^user_id and f.status == "accepted",
      select: f.followee_id
  end

  @doc "Users followed by `viewer` who also follow `target` (\"Followed by x, y\")."
  def mutual_followers(%User{} = viewer, %User{} = target, limit \\ 3) do
    from(u in User,
      join: f1 in Follow,
      on: f1.follower_id == u.id and f1.followee_id == ^target.id and f1.status == "accepted",
      join: f2 in Follow,
      on: f2.followee_id == u.id and f2.follower_id == ^viewer.id and f2.status == "accepted",
      limit: ^limit
    )
    |> Repo.all()
  end

  defp bump_follow_counts(follower_id, followee_id, delta) do
    from(u in User, where: u.id == ^follower_id) |> Repo.update_all(inc: [following_count: delta])
    from(u in User, where: u.id == ^followee_id) |> Repo.update_all(inc: [followers_count: delta])
  end

  ## Blocks

  @doc "Blocks `target`: removes follows in both directions."
  def block(%User{id: id}, %User{id: id}), do: {:error, :cannot_block_self}

  def block(%User{} = user, %User{} = target) do
    Repo.transact(fn ->
      unfollow(user, target)
      unfollow(target, user)

      Repo.delete_all(
        from c in CloseFriend, where: c.user_id == ^user.id and c.friend_id == ^target.id
      )

      %Block{blocker_id: user.id, blocked_id: target.id}
      |> Repo.insert(on_conflict: :nothing, conflict_target: [:blocker_id, :blocked_id])
    end)
  end

  def unblock(%User{} = user, %User{} = target) do
    Repo.delete_all(
      from b in Block, where: b.blocker_id == ^user.id and b.blocked_id == ^target.id
    )

    :ok
  end

  def blocking?(nil, _), do: false

  def blocking?(%User{id: uid}, %User{id: tid}),
    do: Repo.exists?(from b in Block, where: b.blocker_id == ^uid and b.blocked_id == ^tid)

  def blocked_between?(nil, _), do: false
  def blocked_between?(_, nil), do: false

  def blocked_between?(a, b) do
    Repo.exists?(
      from bl in Block,
        where:
          (bl.blocker_id == ^a and bl.blocked_id == ^b) or
            (bl.blocker_id == ^b and bl.blocked_id == ^a)
    )
  end

  def list_blocked(%User{id: id}) do
    from(u in User,
      join: b in Block,
      on: b.blocked_id == u.id,
      where: b.blocker_id == ^id,
      order_by: [desc: b.inserted_at]
    )
    |> Repo.all()
  end

  @doc """
  Subquery of user IDs hidden from `viewer_id`: a block in either direction, or
  an account an admin suspended.
  """
  def blocked_ids_query(viewer_id) do
    suspended = from(u in User, where: not is_nil(u.suspended_at), select: u.id)

    from b in Block,
      union: ^suspended,
      where: b.blocker_id == ^viewer_id or b.blocked_id == ^viewer_id,
      select:
        fragment(
          "CASE WHEN ? = ? THEN ? ELSE ? END",
          b.blocker_id,
          ^viewer_id,
          b.blocked_id,
          b.blocker_id
        )
  end

  ## Mutes

  def mute(%User{} = user, %User{} = target, opts \\ []) do
    %Mute{
      user_id: user.id,
      muted_id: target.id,
      mute_posts: Keyword.get(opts, :posts, true),
      mute_stories: Keyword.get(opts, :stories, true)
    }
    |> Repo.insert(
      on_conflict: {:replace, [:mute_posts, :mute_stories]},
      conflict_target: [:user_id, :muted_id]
    )
  end

  def unmute(%User{} = user, %User{} = target) do
    Repo.delete_all(from m in Mute, where: m.user_id == ^user.id and m.muted_id == ^target.id)
    :ok
  end

  def get_mute(nil, _), do: nil
  def get_mute(%User{id: uid}, %User{id: tid}), do: Repo.get_by(Mute, user_id: uid, muted_id: tid)

  def muted_ids_query(user_id, :posts),
    do: from(m in Mute, where: m.user_id == ^user_id and m.mute_posts, select: m.muted_id)

  def muted_ids_query(user_id, :stories),
    do: from(m in Mute, where: m.user_id == ^user_id and m.mute_stories, select: m.muted_id)

  ## Close friends

  def add_close_friend(%User{id: id}, %User{id: id}), do: {:error, :cannot_add_self}

  def add_close_friend(%User{} = user, %User{} = friend) do
    %CloseFriend{user_id: user.id, friend_id: friend.id}
    |> Repo.insert(on_conflict: :nothing, conflict_target: [:user_id, :friend_id])
  end

  def remove_close_friend(%User{} = user, %User{} = friend) do
    Repo.delete_all(
      from c in CloseFriend, where: c.user_id == ^user.id and c.friend_id == ^friend.id
    )

    :ok
  end

  def list_close_friends(%User{id: id}) do
    from(u in User,
      join: c in CloseFriend,
      on: c.friend_id == u.id,
      where: c.user_id == ^id,
      order_by: u.username
    )
    |> Repo.all()
  end

  def close_friend?(%User{id: owner_id}, %User{id: viewer_id}),
    do:
      Repo.exists?(
        from c in CloseFriend, where: c.user_id == ^owner_id and c.friend_id == ^viewer_id
      )

  def close_friend?(_, _), do: false

  ## Visibility

  @doc """
  Whether `viewer` (may be nil) can see `owner`'s posts, stories and lists.
  """
  def can_view_content?(viewer, %User{} = owner) do
    viewer_id = viewer && viewer.id

    cond do
      viewer_id == owner.id -> true
      User.suspended?(owner) -> false
      blocked_between?(viewer_id, owner.id) -> false
      not owner.is_private -> true
      is_nil(viewer) -> false
      true -> following?(viewer, owner)
    end
  end

  @doc """
  Restricts a query whose author binding is named `:author` to authors the
  viewer may see (public or followed, never blocked).
  """
  def visible_authors(query, nil) do
    where(query, [author: a], a.is_private == false and is_nil(a.suspended_at))
  end

  def visible_authors(query, %User{id: viewer_id}) do
    following = following_ids_query(viewer_id)
    blocked = blocked_ids_query(viewer_id)

    where(
      query,
      [author: a],
      (a.id == ^viewer_id or a.is_private == false or a.id in subquery(following)) and
        a.id not in subquery(blocked) and is_nil(a.suspended_at)
    )
  end

  defp paginate(query, opts) do
    limit = min(Keyword.get(opts, :limit, 50), 200)
    offset = Keyword.get(opts, :offset, 0)
    query |> limit(^limit) |> offset(^offset)
  end
end
