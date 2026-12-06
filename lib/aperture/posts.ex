defmodule Aperture.Posts do
  @moduledoc """
  Posts (photos, carousels and reels), engagement (likes, comments, saves),
  hashtags, tags and the feeds built from them.

  ## Display dates

  Every post has a creator-chosen `display_at`. It decides where the post sits
  in feeds and profile grids, and when it becomes visible:

    * `display_at` in the past → the post is *backdated* and shows immediately at
      that point in the timeline.
    * `display_at` in the future → the post is *scheduled*; only its creator can
      see it until that moment arrives.

  Mention and tag notifications are deferred until a post is actually visible
  (see `Aperture.Posts.Publisher`).
  """

  import Ecto.Query, warn: false

  alias Aperture.Repo
  alias Aperture.Accounts
  alias Aperture.Accounts.User
  alias Aperture.Media
  alias Aperture.Media.Asset
  alias Aperture.Posts.{Post, PostTag, Hashtag, Like, Comment, CommentLike, Collection, Save}
  alias Aperture.{Social, Notifications}

  @max_media 20
  @max_pins 3
  @default_limit 24

  @mention_regex ~r/(?<![\w@])@([A-Za-z0-9._]{2,30})/
  @hashtag_regex ~r/(?<![\w&#])#([\p{L}\p{N}_]{1,100})/u

  def topic(post_id), do: "post:#{post_id}"
  def subscribe(post_id), do: Phoenix.PubSub.subscribe(Aperture.PubSub, topic(post_id))
  defp broadcast(post_id, msg), do: Phoenix.PubSub.broadcast(Aperture.PubSub, topic(post_id), msg)

  ## ── Creating & editing ───────────────────────────────────────────────

  @doc """
  Creates a post from already-uploaded media.

  `attrs` (string or atom keys):
    * `media_ids` (required) – IDs of the user's unattached media, in order
    * `kind` – `photo`, `carousel` or `reel` (inferred when omitted)
    * `caption`, `location`, `audio_name`
    * `display_at` – the date the post shows as (ISO 8601). Defaults to now.
    * `status` – `published` (default), `draft` or `archived`
    * `comments_disabled`, `hide_like_count`
    * `tagged_usernames` – list of usernames to tag, or maps with `username`, `x`, `y`
    * `alt_texts` – list of alt texts matching `media_ids`
  """
  def create_post(%User{} = user, attrs) do
    attrs = normalize_keys(attrs)
    media_ids = List.wrap(attrs["media_ids"] || [])

    with :ok <- validate_media_count(media_ids),
         {:ok, assets} <- Media.get_unattached_assets(user, media_ids),
         {:ok, kind} <- infer_kind(attrs["kind"], assets) do
      attrs = attrs |> Map.put("kind", kind) |> parse_display_at()

      Repo.transact(fn ->
        with {:ok, post} <-
               %Post{user_id: user.id} |> Post.create_changeset(attrs) |> Repo.insert() do
          attach_media(post, assets, attrs["alt_texts"])
          sync_hashtags(post, nil)
          set_tags(post, attrs["tagged_usernames"])
          {:ok, post}
        end
      end)
      |> case do
        {:ok, post} ->
          post = get_post!(post.id)
          maybe_deliver_publication(post)
          {:ok, post}

        error ->
          error
      end
    end
  end

  @doc "Updates editable fields of a post (caption, display date, status, toggles, tags, alt text)."
  def update_post(%User{id: uid}, %Post{user_id: uid} = post, attrs) do
    attrs = attrs |> normalize_keys() |> parse_display_at()
    old_caption = post.caption

    Repo.transact(fn ->
      with {:ok, removed} <- arrange_media(post, attrs["media_ids"]),
           {:ok, updated} <- post |> Post.update_changeset(attrs) |> Repo.update() do
        if Map.has_key?(attrs, "caption"), do: sync_hashtags(updated, old_caption)

        if Map.has_key?(attrs, "tagged_usernames"),
          do: set_tags(updated, attrs["tagged_usernames"])

        if is_list(attrs["alt_texts"]), do: update_alt_texts(updated, attrs["alt_texts"])
        {:ok, {updated, removed}}
      end
    end)
    |> case do
      {:ok, {updated, removed}} ->
        Enum.each(removed, &Media.delete_files/1)
        updated = get_post!(updated.id)

        if updated.notified_at && Map.has_key?(attrs, "caption"),
          do: notify_new_mentions(updated, old_caption)

        maybe_deliver_publication(updated)
        broadcast(updated.id, {:post_updated, updated})
        {:ok, updated}

      error ->
        error
    end
  end

  def update_post(_user, _post, _attrs), do: {:error, :forbidden}

  def change_post(%Post{} = post, attrs \\ %{}), do: Post.update_changeset(post, attrs)

  def archive_post(user, post), do: update_post(user, post, %{"status" => "archived"})
  def unarchive_post(user, post), do: update_post(user, post, %{"status" => "published"})

  @doc "Changes when a post shows (reschedule or backdate)."
  def set_display_at(user, post, display_at),
    do: update_post(user, post, %{"display_at" => display_at})

  def delete_post(%User{id: uid}, %Post{user_id: uid} = post) do
    post = Repo.preload(post, [:media, :hashtags], force: true)

    Repo.transact(fn ->
      decrement_hashtags(Enum.map(post.hashtags, & &1.id))
      Repo.delete(post)
    end)
    |> tap(fn
      {:ok, _} ->
        Enum.each(post.media, &Media.delete_files/1)
        broadcast(post.id, {:post_deleted, post.id})

      _ ->
        :ok
    end)
  end

  def delete_post(_user, _post), do: {:error, :forbidden}

  def pin_post(%User{id: uid}, %Post{user_id: uid} = post) do
    pinned =
      Repo.aggregate(
        from(p in Post, where: p.user_id == ^uid and not is_nil(p.pinned_at)),
        :count
      )

    cond do
      post.pinned_at -> {:ok, post}
      pinned >= @max_pins -> {:error, "you can pin up to #{@max_pins} posts"}
      true -> post |> Ecto.Changeset.change(pinned_at: DateTime.utc_now()) |> Repo.update()
    end
  end

  def pin_post(_, _), do: {:error, :forbidden}

  def unpin_post(%User{id: uid}, %Post{user_id: uid} = post),
    do: post |> Ecto.Changeset.change(pinned_at: nil) |> Repo.update()

  def unpin_post(_, _), do: {:error, :forbidden}

  defp validate_media_count([]), do: {:error, "at least one media item is required"}

  defp validate_media_count(ids) when length(ids) > @max_media,
    do: {:error, "a post can have at most #{@max_media} media items"}

  defp validate_media_count(_), do: :ok

  defp infer_kind(kind, assets) do
    case {kind, assets} do
      {"reel", [%Asset{kind: "video"}]} ->
        {:ok, "reel"}

      {"reel", _} ->
        {:error, "a reel must be exactly one video"}

      {nil, [%Asset{kind: "video"}]} ->
        {:ok, "reel"}

      {k, [_]} when k in [nil, "photo"] ->
        {:ok, "photo"}

      {k, [_ | _]} when k in [nil, "carousel", "photo"] ->
        {:ok, "carousel"}

      {"carousel", [_]} ->
        {:ok, "carousel"}

      {k, _} when k not in [nil, "photo", "carousel", "reel"] ->
        {:error, "kind must be photo, carousel or reel"}

      _ ->
        {:ok, "carousel"}
    end
  end

  defp attach_media(post, assets, alt_texts) do
    alt_texts = List.wrap(alt_texts)

    assets
    |> Enum.with_index()
    |> Enum.each(fn {asset, i} ->
      alt = Enum.at(alt_texts, i)
      changes = [post_id: post.id, position: i]

      changes =
        if is_binary(alt) and alt != "",
          do: Keyword.put(changes, :alt_text, String.slice(alt, 0, 1000)),
          else: changes

      asset |> Ecto.Changeset.change(changes) |> Repo.update!()
    end)
  end

  # Editing a post's media: `ids` lists some of its own items, each once, in their new order.
  # Items left out are deleted (their files once the transaction commits), and the post's kind
  # follows what's left: one photo is a photo post, one video a reel. Likes and comments stay.
  defp arrange_media(_post, nil), do: {:ok, []}

  defp arrange_media(post, ids) when is_list(ids) do
    media = post |> Repo.preload(:media, force: true) |> Map.get(:media)
    by_id = Map.new(media, &{&1.id, &1})
    ids = Enum.map(ids, &to_id/1)

    cond do
      ids == [] ->
        {:error, "a post keeps at least one photo or video"}

      Enum.uniq(ids) != ids or not Enum.all?(ids, &Map.has_key?(by_id, &1)) ->
        {:error, "media_ids must list this post's own media, each once"}

      true ->
        kept = Enum.map(ids, &Map.fetch!(by_id, &1))
        removed = Enum.reject(media, &(&1.id in ids))

        kept
        |> Enum.with_index()
        |> Enum.each(fn {asset, i} ->
          from(a in Asset, where: a.id == ^asset.id) |> Repo.update_all(set: [position: i])
        end)

        Enum.each(removed, &Repo.delete!/1)

        kind =
          case kept do
            [%Asset{kind: "video"}] -> "reel"
            [_] -> "photo"
            _ -> "carousel"
          end

        from(p in Post, where: p.id == ^post.id) |> Repo.update_all(set: [kind: kind])
        {:ok, removed}
    end
  end

  defp arrange_media(_post, _), do: {:error, "media_ids must be a list"}

  defp to_id(id) when is_integer(id), do: id

  defp to_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp to_id(_), do: nil

  defp update_alt_texts(post, alt_texts) do
    post
    |> Repo.preload(:media, force: true)
    |> Map.get(:media)
    |> Enum.zip(alt_texts)
    |> Enum.each(fn {asset, alt} ->
      if is_binary(alt), do: Media.update_alt_text(asset, alt)
    end)
  end

  ## ── Hashtags, mentions, tags ─────────────────────────────────────────

  @doc "Extracts unique, downcased hashtags from text."
  def extract_hashtags(nil), do: []

  def extract_hashtags(text) do
    @hashtag_regex
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [tag] -> String.downcase(tag) end)
    |> Enum.uniq()
    |> Enum.take(30)
  end

  @doc "Extracts unique usernames mentioned with @ in text."
  def extract_mentions(nil), do: []

  def extract_mentions(text) do
    @mention_regex
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [u] -> u |> String.trim_trailing(".") |> String.downcase() end)
    |> Enum.uniq()
  end

  defp sync_hashtags(post, old_caption) do
    new_tags = extract_hashtags(post.caption)

    if is_nil(old_caption) or new_tags != extract_hashtags(old_caption) do
      old_ids =
        from(ph in "post_hashtags", where: ph.post_id == ^post.id, select: ph.hashtag_id)
        |> Repo.all()

      decrement_hashtags(old_ids)
      from(ph in "post_hashtags", where: ph.post_id == ^post.id) |> Repo.delete_all()

      now = DateTime.utc_now()

      ids =
        Enum.map(new_tags, fn name ->
          Repo.insert!(%Hashtag{name: name, posts_count: 1, inserted_at: now},
            on_conflict: [inc: [posts_count: 1]],
            conflict_target: :name,
            returning: true
          )
          |> then(fn
            %Hashtag{id: nil} -> Repo.get_by!(Hashtag, name: name)
            h -> h
          end)
          |> Map.fetch!(:id)
        end)

      Repo.insert_all("post_hashtags", Enum.map(ids, &%{post_id: post.id, hashtag_id: &1}),
        on_conflict: :nothing
      )
    end
  end

  defp decrement_hashtags([]), do: :ok

  defp decrement_hashtags(ids) do
    from(h in Hashtag, where: h.id in ^ids) |> Repo.update_all(inc: [posts_count: -1])
  end

  defp set_tags(_post, nil), do: :ok

  defp set_tags(post, tags) when is_list(tags) do
    entries =
      tags
      |> Enum.map(fn
        %{} = t -> {t["username"] || t[:username], t["x"] || t[:x], t["y"] || t[:y]}
        name when is_binary(name) -> {name, nil, nil}
      end)
      |> Enum.reject(fn {name, _, _} -> is_nil(name) end)

    users =
      entries
      |> Enum.map(&elem(&1, 0))
      |> Accounts.list_users_by_usernames()
      |> Map.new(&{String.downcase(&1.username), &1})

    existing =
      from(t in PostTag, where: t.post_id == ^post.id, select: t.user_id)
      |> Repo.all()
      |> MapSet.new()

    from(t in PostTag, where: t.post_id == ^post.id) |> Repo.delete_all()
    now = DateTime.utc_now()

    rows =
      for {name, x, y} <- entries,
          user = users[String.downcase(String.trim_leading(name, "@"))],
          user != nil,
          uniq: true do
        %{post_id: post.id, user_id: user.id, x: to_float(x), y: to_float(y), inserted_at: now}
      end
      |> Enum.uniq_by(& &1.user_id)

    Repo.insert_all(PostTag, rows)

    # Tag notifications for newly tagged people on already-visible posts.
    if post.notified_at do
      for row <- rows, not MapSet.member?(existing, row.user_id) do
        Notifications.notify(row.user_id, post.user_id, "tag", %{post_id: post.id})
      end
    end

    :ok
  end

  defp set_tags(_post, _), do: :ok

  defp to_float(nil), do: nil
  defp to_float(n) when is_number(n), do: n / 1

  defp to_float(s) when is_binary(s) do
    case Float.parse(s) do
      {f, _} -> f
      :error -> nil
    end
  end

  ## ── Publication (deferred notifications) ─────────────────────────────

  @doc false
  def maybe_deliver_publication(%Post{} = post) do
    if is_nil(post.notified_at) and visible_now?(post), do: deliver_publication(post), else: :ok
  end

  @doc false
  def deliver_publication(%Post{} = post) do
    {count, _} =
      from(p in Post, where: p.id == ^post.id and is_nil(p.notified_at))
      |> Repo.update_all(set: [notified_at: DateTime.utc_now()])

    if count == 1 do
      post = Repo.preload(post, [tags: []], force: true)

      for tag <- post.tags do
        Notifications.notify(tag.user_id, post.user_id, "tag", %{post_id: post.id})
      end

      for user <- Accounts.list_users_by_usernames(extract_mentions(post.caption)) do
        Notifications.notify(user.id, post.user_id, "mention", %{post_id: post.id})
      end

      Phoenix.PubSub.broadcast(Aperture.PubSub, "feed:#{post.user_id}", {:new_post, post.id})
    end

    :ok
  end

  @doc "Delivers publication side effects for scheduled posts whose time has come."
  def deliver_due_publications do
    now = DateTime.utc_now()

    from(p in Post,
      where: is_nil(p.notified_at) and p.status == "published" and p.display_at <= ^now,
      limit: 500
    )
    |> Repo.all()
    |> Enum.each(&deliver_publication/1)
  end

  defp notify_new_mentions(post, old_caption) do
    new = extract_mentions(post.caption) -- extract_mentions(old_caption)

    for user <- Accounts.list_users_by_usernames(new) do
      Notifications.notify(user.id, post.user_id, "mention", %{post_id: post.id})
    end
  end

  defp visible_now?(%Post{status: "published", display_at: at}),
    do: DateTime.compare(at, DateTime.utc_now()) != :gt

  defp visible_now?(_), do: false

  ## ── Reading ──────────────────────────────────────────────────────────

  @preloads [:user, media: [], tags: :user]

  def preloads, do: @preloads

  def get_post!(id), do: Post |> Repo.get!(id) |> Repo.preload(@preloads)
  def get_post(id), do: Post |> Repo.get(id) |> then(&(&1 && Repo.preload(&1, @preloads)))

  @doc """
  Fetches a post if `viewer` may see it: published, its display date has arrived,
  and its author is visible. Creators always see their own posts.
  """
  def get_visible_post(viewer, id) do
    with {int_id, ""} <- Integer.parse(to_string(id)),
         %Post{} = post <- get_post(int_id),
         true <- can_view_post?(viewer, post) do
      {:ok, put_viewer_state(post, viewer)}
    else
      _ -> {:error, :not_found}
    end
  end

  def can_view_post?(viewer, %Post{} = post) do
    post = Repo.preload(post, :user)

    cond do
      viewer && viewer.id == post.user_id -> true
      not visible_now?(post) -> false
      true -> Social.can_view_content?(viewer, post.user)
    end
  end

  def get_own_post(%User{id: uid}, id) do
    case Repo.get_by(Post, id: id, user_id: uid) do
      nil -> {:error, :not_found}
      post -> {:ok, Repo.preload(post, @preloads)}
    end
  end

  # Every list of posts leaves out suspended accounts.
  defp base_query do
    from p in Post,
      as: :post,
      join: a in assoc(p, :user),
      as: :author,
      where: is_nil(a.suspended_at)
  end

  defp published_now(query) do
    now = DateTime.utc_now()
    where(query, [post: p], p.status == "published" and p.display_at <= ^now)
  end

  defp newest_first(query), do: order_by(query, [post: p], desc: p.display_at, desc: p.id)

  @doc """
  The home feed: posts from people the viewer follows plus their own, newest
  display date first. Options: `:limit`, `:cursor`, `:favorites_only`.
  """
  def feed(%User{id: viewer_id} = viewer, opts \\ []) do
    following = Social.following_ids_query(viewer_id)
    muted = Social.muted_ids_query(viewer_id, :posts)

    query =
      base_query()
      |> published_now()
      |> where([post: p], p.user_id == ^viewer_id or p.user_id in subquery(following))
      |> where([post: p], p.user_id not in subquery(muted))

    query =
      if opts[:favorites_only] do
        favs =
          from(f in Aperture.Social.Follow,
            where: f.follower_id == ^viewer_id and f.favorite,
            select: f.followee_id
          )

        where(query, [post: p], p.user_id in subquery(favs))
      else
        query
      end

    query |> newest_first() |> page(opts) |> load(viewer)
  end

  @doc "Profile grid. `tab` is `:posts`, `:reels` or `:tagged`."
  def list_profile_posts(viewer, %User{} = owner, tab \\ :posts, opts \\ []) do
    if Social.can_view_content?(viewer, owner) do
      query =
        case tab do
          :posts ->
            base_query()
            |> where([post: p], p.user_id == ^owner.id)
            |> order_by([post: p], desc_nulls_last: p.pinned_at)

          :reels ->
            base_query() |> where([post: p], p.user_id == ^owner.id and p.kind == "reel")

          :tagged ->
            tagged = from(t in PostTag, where: t.user_id == ^owner.id, select: t.post_id)

            base_query()
            |> where([post: p], p.id in subquery(tagged))
            |> Social.visible_authors(viewer)
        end

      query |> published_now() |> newest_first() |> page(opts) |> load(viewer)
    else
      []
    end
  end

  @doc "The creator's scheduled posts, soonest first."
  def list_scheduled(%User{id: uid} = user, opts \\ []) do
    now = DateTime.utc_now()

    base_query()
    |> where([post: p], p.user_id == ^uid and p.status == "published" and p.display_at > ^now)
    |> order_by([post: p], asc: p.display_at, asc: p.id)
    |> page(opts)
    |> load(user)
  end

  def list_drafts(%User{id: uid} = user, opts \\ []) do
    base_query()
    |> where([post: p], p.user_id == ^uid and p.status == "draft")
    |> order_by([post: p], desc: p.updated_at)
    |> page(opts)
    |> load(user)
  end

  def list_archived(%User{id: uid} = user, opts \\ []) do
    base_query()
    |> where([post: p], p.user_id == ^uid and p.status == "archived")
    |> newest_first()
    |> page(opts)
    |> load(user)
  end

  @doc "All of a creator's posts in any state, for agents managing their content."
  def list_own_posts(%User{id: uid} = user, opts \\ []) do
    query = base_query() |> where([post: p], p.user_id == ^uid)

    query =
      case opts[:status] do
        nil ->
          query

        "scheduled" ->
          where(query, [post: p], p.status == "published" and p.display_at > ^DateTime.utc_now())

        "live" ->
          published_now(query)

        status ->
          where(query, [post: p], p.status == ^status)
      end

    query = if opts[:kind], do: where(query, [post: p], p.kind == ^opts[:kind]), else: query
    query = if opts[:from], do: where(query, [post: p], p.display_at >= ^opts[:from]), else: query
    query = if opts[:to], do: where(query, [post: p], p.display_at <= ^opts[:to]), else: query

    query |> newest_first() |> page(opts) |> load(user)
  end

  def count_visible_posts(%User{id: uid}) do
    base_query()
    |> where([post: p], p.user_id == ^uid)
    |> published_now()
    |> Repo.aggregate(:count)
  end

  def count_scheduled(%User{id: uid}) do
    now = DateTime.utc_now()

    Repo.aggregate(
      from(p in Post,
        where: p.user_id == ^uid and p.status == "published" and p.display_at > ^now
      ),
      :count
    )
  end

  @doc "Explore: popular recent posts from visible accounts, excluding the viewer's own."
  def explore(viewer, opts \\ []) do
    limit = Keyword.get(opts, :limit, 30)
    offset = Keyword.get(opts, :offset, 0)
    since = DateTime.add(DateTime.utc_now(), -Keyword.get(opts, :days, 90), :day)

    query =
      base_query()
      |> published_now()
      |> Social.visible_authors(viewer)
      |> where([post: p], p.display_at >= ^since)

    query = if viewer, do: where(query, [post: p], p.user_id != ^viewer.id), else: query

    query
    |> order_by([post: p],
      desc: fragment("(? + 2 * ? + 3 * ?)", p.likes_count, p.comments_count, p.saves_count),
      desc: p.display_at
    )
    |> limit(^limit)
    |> offset(^offset)
    |> Repo.all()
    |> then(&fallback_recent(&1, viewer, limit, offset))
    |> Repo.preload(@preloads)
    |> put_viewer_state(viewer)
  end

  # Young instances have little engagement inside the window; widen it.
  defp fallback_recent([], viewer, limit, 0) do
    base_query()
    |> published_now()
    |> Social.visible_authors(viewer)
    |> newest_first()
    |> limit(^limit)
    |> Repo.all()
  end

  defp fallback_recent(posts, _, _, _), do: posts

  @doc "Reels tab: reels from visible accounts, newest first."
  def reels_feed(viewer, opts \\ []) do
    query =
      base_query()
      |> published_now()
      |> where([post: p], p.kind == "reel")
      |> Social.visible_authors(viewer)

    query =
      if viewer do
        muted = Social.muted_ids_query(viewer.id, :posts)
        where(query, [post: p], p.user_id not in subquery(muted))
      else
        query
      end

    query |> newest_first() |> page(opts) |> load(viewer)
  end

  def hashtag_posts(viewer, name, opts \\ []) do
    name = name |> String.trim_leading("#") |> String.downcase()

    query =
      base_query()
      |> join(:inner, [post: p], ph in "post_hashtags", as: :ph, on: ph.post_id == p.id)
      |> join(:inner, [ph: ph], h in Hashtag, as: :hashtag, on: h.id == ph.hashtag_id)
      |> where([hashtag: h], h.name == ^name)
      |> published_now()
      |> Social.visible_authors(viewer)

    query =
      case opts[:sort] do
        :top ->
          order_by(query, [post: p], desc: p.likes_count + p.comments_count, desc: p.display_at)

        _ ->
          newest_first(query)
      end

    query |> page(opts) |> load(viewer)
  end

  def get_hashtag(name),
    do: Repo.get_by(Hashtag, name: name |> String.trim_leading("#") |> String.downcase())

  def count_hashtag_posts(viewer, name) do
    name = name |> String.trim_leading("#") |> String.downcase()

    base_query()
    |> join(:inner, [post: p], ph in "post_hashtags", as: :ph, on: ph.post_id == p.id)
    |> join(:inner, [ph: ph], h in Hashtag, as: :hashtag, on: h.id == ph.hashtag_id)
    |> where([hashtag: h], h.name == ^name)
    |> published_now()
    |> Social.visible_authors(viewer)
    |> Repo.aggregate(:count)
  end

  def search_hashtags(query, limit \\ 10) do
    q = query |> String.trim() |> String.trim_leading("#") |> String.downcase()

    if q == "" do
      []
    else
      from(h in Hashtag,
        where: fragment("instr(?, ?) > 0", h.name, ^q) and h.posts_count > 0,
        order_by: [desc: fragment("instr(?, ?) = 1", h.name, ^q), desc: h.posts_count],
        limit: ^limit
      )
      |> Repo.all()
    end
  end

  def location_posts(viewer, location, opts \\ []) do
    base_query()
    |> where([post: p], fragment("lower(?)", p.location) == ^String.downcase(location))
    |> published_now()
    |> Social.visible_authors(viewer)
    |> newest_first()
    |> page(opts)
    |> load(viewer)
  end

  def search_locations(query, limit \\ 10) do
    q = String.trim(query)

    if q == "" do
      []
    else
      now = DateTime.utc_now()

      from(p in Post,
        where:
          not is_nil(p.location) and fragment("instr(lower(?), lower(?)) > 0", p.location, ^q),
        where: p.status == "published" and p.display_at <= ^now,
        group_by: p.location,
        select: %{name: p.location, posts_count: count(p.id)},
        order_by: [desc: count(p.id)],
        limit: ^limit
      )
      |> Repo.all()
    end
  end

  defp page(query, opts) do
    limit = opts |> Keyword.get(:limit, @default_limit) |> min(100) |> max(1)

    query =
      case decode_cursor(opts[:cursor]) do
        {at, id} ->
          where(query, [post: p], p.display_at < ^at or (p.display_at == ^at and p.id < ^id))

        nil ->
          query
      end

    limit(query, ^limit)
  end

  defp load(query, viewer) do
    query |> Repo.all() |> Repo.preload(@preloads) |> put_viewer_state(viewer)
  end

  @doc "Opaque pagination cursor pointing after `post`."
  def cursor_for(nil), do: nil
  def cursor_for([]), do: nil
  def cursor_for(posts) when is_list(posts), do: posts |> List.last() |> cursor_for()

  def cursor_for(%Post{display_at: at, id: id}),
    do: Base.url_encode64("#{DateTime.to_iso8601(at)}|#{id}", padding: false)

  defp decode_cursor(nil), do: nil

  defp decode_cursor(cursor) do
    with {:ok, raw} <- Base.url_decode64(cursor, padding: false),
         [iso, id] <- String.split(raw, "|"),
         {:ok, at, _} <- DateTime.from_iso8601(iso),
         {id, ""} <- Integer.parse(id) do
      {at, id}
    else
      _ -> nil
    end
  end

  @doc "Fills `liked_by_viewer` and `saved_by_viewer`."
  def put_viewer_state(posts, nil), do: posts

  def put_viewer_state(%Post{} = post, viewer), do: hd(put_viewer_state([post], viewer))

  def put_viewer_state(posts, %User{id: uid}) when is_list(posts) do
    ids = Enum.map(posts, & &1.id)

    liked =
      from(l in Like, where: l.user_id == ^uid and l.post_id in ^ids, select: l.post_id)
      |> Repo.all()
      |> MapSet.new()

    saved =
      from(s in Save, where: s.user_id == ^uid and s.post_id in ^ids, select: s.post_id)
      |> Repo.all()
      |> MapSet.new()

    Enum.map(posts, fn p ->
      %{
        p
        | liked_by_viewer: MapSet.member?(liked, p.id),
          saved_by_viewer: MapSet.member?(saved, p.id)
      }
    end)
  end

  def record_view(%Post{id: id}) do
    from(p in Post, where: p.id == ^id) |> Repo.update_all(inc: [views_count: 1])
    :ok
  end

  ## ── Likes ────────────────────────────────────────────────────────────

  def like_post(%User{} = user, %Post{} = post) do
    with true <- can_view_post?(user, post) || {:error, :not_found} do
      case Repo.insert(%Like{user_id: user.id, post_id: post.id},
             on_conflict: :nothing,
             conflict_target: [:post_id, :user_id]
           ) do
        {:ok, %Like{id: nil}} ->
          {:ok, post}

        {:ok, _like} ->
          {1, _} =
            from(p in Post, where: p.id == ^post.id) |> Repo.update_all(inc: [likes_count: 1])

          Notifications.notify(post.user_id, user.id, "like", %{post_id: post.id})
          broadcast_counts(post.id)
          {:ok, %{post | likes_count: post.likes_count + 1, liked_by_viewer: true}}

        error ->
          error
      end
    end
  end

  def unlike_post(%User{} = user, %Post{} = post) do
    case Repo.delete_all(from l in Like, where: l.user_id == ^user.id and l.post_id == ^post.id) do
      {1, _} ->
        from(p in Post, where: p.id == ^post.id) |> Repo.update_all(inc: [likes_count: -1])
        Notifications.retract(post.user_id, user.id, "like", %{post_id: post.id})
        broadcast_counts(post.id)
        {:ok, %{post | likes_count: max(post.likes_count - 1, 0), liked_by_viewer: false}}

      _ ->
        {:ok, %{post | liked_by_viewer: false}}
    end
  end

  def list_likers(%Post{id: post_id}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    from(u in User,
      join: l in Like,
      on: l.user_id == u.id,
      where: l.post_id == ^post_id,
      order_by: [desc: l.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  defp broadcast_counts(post_id) do
    case Repo.one(
           from p in Post,
             where: p.id == ^post_id,
             select: %{likes_count: p.likes_count, comments_count: p.comments_count}
         ) do
      nil -> :ok
      counts -> broadcast(post_id, {:post_counts, post_id, counts})
    end
  end

  ## ── Comments ─────────────────────────────────────────────────────────

  @doc "Adds a comment (or a reply when `parent_id` is given)."
  def add_comment(%User{} = user, %Post{} = post, attrs) do
    attrs = normalize_keys(attrs)

    cond do
      not can_view_post?(user, post) ->
        {:error, :not_found}

      post.comments_disabled and post.user_id != user.id ->
        {:error, "comments are turned off for this post"}

      true ->
        parent = resolve_parent(post, attrs["parent_id"])

        if attrs["parent_id"] && is_nil(parent) do
          {:error, "parent comment not found"}
        else
          comment = %Comment{user_id: user.id, post_id: post.id, parent_id: parent && parent.id}

          Repo.transact(fn ->
            with {:ok, comment} <- comment |> Comment.changeset(attrs) |> Repo.insert() do
              from(p in Post, where: p.id == ^post.id)
              |> Repo.update_all(inc: [comments_count: 1])

              if parent,
                do:
                  from(c in Comment, where: c.id == ^parent.id)
                  |> Repo.update_all(inc: [replies_count: 1])

              {:ok, comment}
            end
          end)
          |> case do
            {:ok, comment} ->
              comment = Repo.preload(comment, :user)
              notify_comment(user, post, parent, comment)
              broadcast(post.id, {:comment_added, comment})
              broadcast_counts(post.id)
              {:ok, comment}

            error ->
              error
          end
        end
    end
  end

  # Replies are kept one level deep, like Instagram: replying to a reply attaches to its root.
  defp resolve_parent(_post, nil), do: nil

  defp resolve_parent(post, parent_id) do
    case Repo.get_by(Comment, id: parent_id, post_id: post.id) do
      %Comment{parent_id: nil} = c -> c
      %Comment{parent_id: root_id} -> Repo.get(Comment, root_id)
      nil -> nil
    end
  end

  defp notify_comment(user, post, parent, comment) do
    if parent && parent.user_id != user.id do
      Notifications.notify(parent.user_id, user.id, "reply", %{
        post_id: post.id,
        comment_id: comment.id
      })
    end

    if is_nil(parent) or parent.user_id != post.user_id do
      Notifications.notify(post.user_id, user.id, "comment", %{
        post_id: post.id,
        comment_id: comment.id
      })
    end

    for mentioned <- Accounts.list_users_by_usernames(extract_mentions(comment.body)),
        mentioned.id not in [post.user_id, parent && parent.user_id] do
      Notifications.notify(mentioned.id, user.id, "mention", %{
        post_id: post.id,
        comment_id: comment.id
      })
    end
  end

  @doc "Deletes a comment. Allowed for the comment's author and the post's owner."
  def delete_comment(%User{} = user, %Comment{} = comment) do
    comment = Repo.preload(comment, :post)

    if user.id in [comment.user_id, comment.post.user_id] do
      removed = 1 + if(is_nil(comment.parent_id), do: comment.replies_count, else: 0)

      Repo.transact(fn ->
        Repo.delete!(comment)

        from(p in Post, where: p.id == ^comment.post_id)
        |> Repo.update_all(inc: [comments_count: -removed])

        if comment.parent_id,
          do:
            from(c in Comment, where: c.id == ^comment.parent_id)
            |> Repo.update_all(inc: [replies_count: -1])

        {:ok, comment}
      end)
      |> tap(fn _ ->
        broadcast(comment.post_id, {:comment_deleted, comment})
        broadcast_counts(comment.post_id)
      end)
    else
      {:error, :forbidden}
    end
  end

  def get_comment(id), do: Repo.get(Comment, id)

  @doc "Top-level comments, pinned first, then oldest first. Replies are preloaded."
  def list_comments(%Post{id: post_id}, viewer, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    blocked =
      if viewer,
        do: Social.blocked_ids_query(viewer.id),
        else: from(u in User, where: false, select: u.id)

    replies_q =
      from(c in Comment,
        where: c.user_id not in subquery(blocked),
        order_by: [asc: c.inserted_at],
        preload: :user
      )

    from(c in Comment,
      where: c.post_id == ^post_id and is_nil(c.parent_id) and c.user_id not in subquery(blocked),
      order_by: [desc_nulls_last: c.pinned_at, asc: c.inserted_at, asc: c.id],
      limit: ^limit,
      offset: ^offset,
      preload: [:user, replies: ^replies_q]
    )
    |> Repo.all()
    |> put_comment_viewer_state(viewer)
  end

  defp put_comment_viewer_state(comments, nil), do: comments

  defp put_comment_viewer_state(comments, %User{id: uid}) do
    all = Enum.flat_map(comments, &[&1 | &1.replies])
    ids = Enum.map(all, & &1.id)

    liked =
      from(l in CommentLike,
        where: l.user_id == ^uid and l.comment_id in ^ids,
        select: l.comment_id
      )
      |> Repo.all()
      |> MapSet.new()

    mark = fn c -> %{c | liked_by_viewer: MapSet.member?(liked, c.id)} end
    Enum.map(comments, fn c -> %{mark.(c) | replies: Enum.map(c.replies, mark)} end)
  end

  def like_comment(%User{} = user, %Comment{} = comment) do
    case Repo.insert(%CommentLike{user_id: user.id, comment_id: comment.id},
           on_conflict: :nothing,
           conflict_target: [:comment_id, :user_id]
         ) do
      {:ok, %CommentLike{id: nil}} ->
        {:ok, comment}

      {:ok, _} ->
        from(c in Comment, where: c.id == ^comment.id) |> Repo.update_all(inc: [likes_count: 1])

        Notifications.notify(comment.user_id, user.id, "comment_like", %{
          post_id: comment.post_id,
          comment_id: comment.id
        })

        {:ok, %{comment | likes_count: comment.likes_count + 1, liked_by_viewer: true}}

      error ->
        error
    end
  end

  def unlike_comment(%User{} = user, %Comment{} = comment) do
    case Repo.delete_all(
           from l in CommentLike, where: l.user_id == ^user.id and l.comment_id == ^comment.id
         ) do
      {1, _} ->
        from(c in Comment, where: c.id == ^comment.id) |> Repo.update_all(inc: [likes_count: -1])
        Notifications.retract(comment.user_id, user.id, "comment_like", %{comment_id: comment.id})
        {:ok, %{comment | likes_count: max(comment.likes_count - 1, 0), liked_by_viewer: false}}

      _ ->
        {:ok, comment}
    end
  end

  @doc "Pins (or unpins) a comment on your own post. One pinned comment per post."
  def toggle_pin_comment(%User{id: uid}, %Comment{} = comment) do
    comment = Repo.preload(comment, :post)

    if comment.post.user_id == uid and is_nil(comment.parent_id) do
      if comment.pinned_at do
        comment |> Ecto.Changeset.change(pinned_at: nil) |> Repo.update()
      else
        from(c in Comment, where: c.post_id == ^comment.post_id)
        |> Repo.update_all(set: [pinned_at: nil])

        comment |> Ecto.Changeset.change(pinned_at: DateTime.utc_now()) |> Repo.update()
      end
    else
      {:error, :forbidden}
    end
  end

  ## ── Saves & collections ──────────────────────────────────────────────

  def save_post(%User{} = user, %Post{} = post, collection_id \\ nil) do
    with true <- can_view_post?(user, post) || {:error, :not_found},
         {:ok, collection_id} <- own_collection_id(user, collection_id) do
      case Repo.get_by(Save, user_id: user.id, post_id: post.id) do
        nil ->
          {:ok, _} =
            Repo.insert(%Save{user_id: user.id, post_id: post.id, collection_id: collection_id})

          from(p in Post, where: p.id == ^post.id) |> Repo.update_all(inc: [saves_count: 1])

        save ->
          save
          |> Ecto.Changeset.change(collection_id: collection_id || save.collection_id)
          |> Repo.update!()
      end

      {:ok, %{post | saved_by_viewer: true}}
    end
  end

  def unsave_post(%User{} = user, %Post{} = post) do
    case Repo.delete_all(from s in Save, where: s.user_id == ^user.id and s.post_id == ^post.id) do
      {1, _} ->
        from(p in Post, where: p.id == ^post.id) |> Repo.update_all(inc: [saves_count: -1])

      _ ->
        :ok
    end

    {:ok, %{post | saved_by_viewer: false}}
  end

  defp own_collection_id(_user, nil), do: {:ok, nil}
  defp own_collection_id(_user, ""), do: {:ok, nil}

  defp own_collection_id(user, id) do
    case Repo.get_by(Collection, id: id, user_id: user.id) do
      nil -> {:error, "collection not found"}
      c -> {:ok, c.id}
    end
  end

  def list_saved(%User{id: uid} = user, opts \\ []) do
    query =
      base_query()
      |> join(:inner, [post: p], s in Save,
        on: s.post_id == p.id and s.user_id == ^uid,
        as: :save
      )
      |> order_by([save: s], desc: s.inserted_at)

    query =
      case opts[:collection_id] do
        nil -> query
        cid -> where(query, [save: s], s.collection_id == ^cid)
      end

    query
    |> published_now()
    |> Social.visible_authors(user)
    |> limit(^Keyword.get(opts, :limit, 60))
    |> load(user)
  end

  def list_collections(%User{id: uid}) do
    from(c in Collection,
      where: c.user_id == ^uid,
      left_join: s in assoc(c, :saves),
      group_by: c.id,
      order_by: [desc: c.updated_at],
      select: %{collection: c, count: count(s.id)}
    )
    |> Repo.all()
  end

  def get_collection(%User{id: uid}, id), do: Repo.get_by(Collection, id: id, user_id: uid)

  def create_collection(%User{} = user, attrs) do
    %Collection{user_id: user.id} |> Collection.changeset(attrs) |> Repo.insert()
  end

  def rename_collection(%User{id: uid}, %Collection{user_id: uid} = c, attrs),
    do: c |> Collection.changeset(attrs) |> Repo.update()

  def delete_collection(%User{id: uid}, %Collection{user_id: uid} = c), do: Repo.delete(c)

  ## ── Helpers ──────────────────────────────────────────────────────────

  @doc false
  def normalize_keys(attrs) when is_map(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end

  @doc """
  Accepts ISO 8601 datetimes, dates (midnight UTC), or `datetime-local` style
  values without a zone, with an optional `"timezone"` offset in minutes.
  """
  def parse_display_at(%{"display_at" => value} = attrs) when is_binary(value) do
    offset = parse_int(attrs["timezone_offset_minutes"])

    case parse_datetime(String.trim(value), offset) do
      {:ok, dt} -> Map.put(attrs, "display_at", dt)
      :error -> attrs
    end
  end

  def parse_display_at(%{"display_at" => %Date{} = d} = attrs),
    do: Map.put(attrs, "display_at", DateTime.new!(d, ~T[12:00:00], "Etc/UTC"))

  def parse_display_at(attrs), do: attrs

  @doc false
  def parse_datetime("", _), do: :error

  def parse_datetime(value, offset_minutes) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} ->
        {:ok, dt}

      {:error, :missing_offset} ->
        naive = NaiveDateTime.from_iso8601!(value)

        {:ok,
         naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(offset_minutes || 0, :minute)}

      {:error, _} ->
        with {:ok, naive} <- NaiveDateTime.from_iso8601(value <> ":00") do
          {:ok,
           naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(offset_minutes || 0, :minute)}
        else
          _ ->
            case Date.from_iso8601(value) do
              {:ok, d} -> {:ok, DateTime.new!(d, ~T[12:00:00], "Etc/UTC")}
              _ -> :error
            end
        end
    end
  rescue
    _ -> :error
  end

  defp parse_int(nil), do: nil
  defp parse_int(i) when is_integer(i), do: i

  defp parse_int(s) when is_binary(s) do
    case Integer.parse(s) do
      {i, _} -> i
      :error -> nil
    end
  end
end
