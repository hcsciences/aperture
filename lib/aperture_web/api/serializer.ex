defmodule ApertureWeb.Api.Serializer do
  @moduledoc "Plain-map JSON representations shared by the REST API and the MCP server."

  alias Aperture.Accounts.User
  alias Aperture.Media
  alias Aperture.Media.Asset
  alias Aperture.Posts.{Post, Comment, Collection}
  alias Aperture.Stories.{Story, Highlight}
  alias Aperture.Messaging.{Conversation, Message}
  alias Aperture.Notifications.Notification

  def absolute(nil), do: nil
  def absolute("http" <> _ = url), do: url
  def absolute(path), do: ApertureWeb.Endpoint.url() <> path

  def iso(nil), do: nil
  def iso(%DateTime{} = dt), do: DateTime.to_iso8601(dt)

  ## Users

  def user_summary(nil), do: nil

  def user_summary(%User{} = u) do
    %{
      id: u.id,
      username: u.username,
      name: u.name,
      avatar_url: avatar_url(u),
      is_verified: u.is_verified,
      is_private: u.is_private,
      account_type: u.account_type
    }
  end

  def user(%User{} = u, extra \\ %{}) do
    u
    |> user_summary()
    |> Map.merge(%{
      bio: u.bio,
      website: u.website,
      pronouns: u.pronouns,
      followers_count: u.followers_count,
      following_count: u.following_count,
      profile_url: absolute("/#{u.username}")
    })
    |> Map.merge(extra)
  end

  def me(%User{} = u, extra \\ %{}) do
    u |> user(extra) |> Map.merge(%{email: u.email, hide_like_counts: u.hide_like_counts})
  end

  def avatar_url(%User{avatar_path: nil}), do: nil
  def avatar_url(%User{avatar_path: p}), do: absolute(Media.url(p))

  ## Media

  def media(%Asset{} = a) do
    %{
      id: a.id,
      type: a.kind,
      url: absolute(Media.display_url(a)),
      original_url: absolute(Media.url(a.path)),
      thumbnail_url: absolute(Media.thumb_url(a)),
      poster_url: if(a.kind == "video", do: absolute(Media.url(a.poster_path))),
      width: a.width,
      height: a.height,
      duration_ms: a.duration_ms,
      content_type: a.content_type,
      byte_size: a.byte_size,
      alt_text: a.alt_text,
      attached: not is_nil(a.post_id) or not is_nil(a.story_id)
    }
  end

  ## Posts

  def post(%Post{} = p, viewer \\ nil) do
    owner? = viewer && viewer.id == p.user_id
    hide_likes? = p.hide_like_count and not owner?

    %{
      id: p.id,
      kind: p.kind,
      caption: p.caption,
      location: p.location,
      audio_name: p.audio_name,
      status: p.status,
      display_at: iso(p.display_at),
      created_at: iso(p.inserted_at),
      edited_at: iso(p.edited_at),
      is_scheduled: Post.scheduled?(p),
      is_backdated: Post.backdated?(p),
      is_pinned: not is_nil(p.pinned_at),
      comments_disabled: p.comments_disabled,
      hide_like_count: p.hide_like_count,
      likes_count: if(hide_likes?, do: nil, else: p.likes_count),
      comments_count: p.comments_count,
      views_count: if(p.kind == "reel", do: p.views_count),
      saves_count: if(owner?, do: p.saves_count),
      url: absolute(post_path(p)),
      author: user_summary(loaded(p.user)),
      media: Enum.map(loaded(p.media) || [], &media/1),
      tagged_users:
        Enum.map(loaded(p.tags) || [], fn t ->
          %{username: loaded(t.user) && t.user.username, x: t.x, y: t.y}
        end),
      hashtags: Aperture.Posts.extract_hashtags(p.caption),
      viewer_has_liked: p.liked_by_viewer,
      viewer_has_saved: p.saved_by_viewer
    }
  end

  def post_path(%Post{kind: "reel", id: id}), do: "/reel/#{id}"
  def post_path(%Post{id: id}), do: "/p/#{id}"

  def posts_page(posts, viewer) do
    %{
      data: Enum.map(posts, &post(&1, viewer)),
      next_cursor: if(posts != [], do: Aperture.Posts.cursor_for(posts))
    }
  end

  ## Comments

  def comment(%Comment{} = c) do
    %{
      id: c.id,
      post_id: c.post_id,
      parent_id: c.parent_id,
      body: c.body,
      author: user_summary(loaded(c.user)),
      likes_count: c.likes_count,
      replies_count: c.replies_count,
      is_pinned: not is_nil(c.pinned_at),
      viewer_has_liked: c.liked_by_viewer,
      created_at: iso(c.inserted_at),
      replies: Enum.map(loaded(c.replies) || [], &comment/1)
    }
  end

  def collection(%{collection: %Collection{} = c, count: n}),
    do: %{id: c.id, name: c.name, posts_count: n}

  def collection(%Collection{} = c), do: %{id: c.id, name: c.name}

  ## Stories

  def story(%Story{} = s, viewer \\ nil) do
    owner? = viewer && viewer.id == s.user_id

    %{
      id: s.id,
      author: user_summary(loaded(s.user)),
      media: if(m = loaded(s.media), do: media(m)),
      caption: s.caption,
      link_url: s.link_url,
      audience: s.audience,
      display_at: iso(s.display_at),
      expires_at: iso(s.expires_at),
      is_active: Story.active?(s),
      is_scheduled: DateTime.compare(s.display_at, DateTime.utc_now()) == :gt,
      views_count: if(owner?, do: s.views_count),
      viewer_has_seen: s.viewed_by_viewer,
      url: absolute("/stories/#{loaded(s.user) && s.user.username}/#{s.id}")
    }
  end

  def highlight(%Highlight{} = h, viewer \\ nil) do
    cover = Aperture.Stories.highlight_cover(h)

    %{
      id: h.id,
      title: h.title,
      position: h.position,
      cover_url: cover && absolute(Media.thumb_url(cover)),
      stories: Enum.map(loaded(h.items) || [], &story(&1.story, viewer)),
      url: absolute("/stories/highlights/#{h.id}")
    }
  end

  ## Messaging

  def conversation(%{conversation: %Conversation{} = c, last_message: last}, viewer) do
    c |> conversation(viewer) |> Map.put(:last_message, last && message(last))
  end

  def conversation(%Conversation{} = c, viewer) do
    %{
      id: c.id,
      title: Aperture.Messaging.display_title(c, viewer),
      is_group: c.is_group,
      participants: Enum.map(loaded(c.users) || [], &user_summary/1),
      last_message_at: iso(c.last_message_at),
      unread: c.unread
    }
  end

  def message(%Message{} = m) do
    %{
      id: m.id,
      conversation_id: m.conversation_id,
      sender: user_summary(loaded(m.sender)),
      body: m.body,
      shared_post:
        case loaded(m.shared_post) do
          %Post{} = p ->
            %{
              id: p.id,
              url: absolute(post_path(p)),
              author: user_summary(loaded(p.user)),
              caption: p.caption
            }

          _ ->
            nil
        end,
      story_id: m.story_id,
      media: if(a = loaded(m.media), do: media(a)),
      reactions: Enum.map(loaded(m.reactions) || [], &%{user_id: &1.user_id, emoji: &1.emoji}),
      created_at: iso(m.inserted_at)
    }
  end

  ## Notifications

  def notification(%Notification{} = n) do
    %{
      id: n.id,
      type: n.type,
      text: Aperture.Notifications.describe(n),
      actor: user_summary(loaded(n.actor)),
      post_id: n.post_id,
      comment_id: n.comment_id,
      story_id: n.story_id,
      comment: notification_comment(loaded(n.comment)),
      read: not is_nil(n.read_at),
      created_at: iso(n.inserted_at)
    }
  end

  # The comment itself, so whoever reads the notification needn't fetch it to answer it.
  defp notification_comment(%Aperture.Posts.Comment{} = c) do
    %{id: c.id, body: c.body, parent_id: c.parent_id}
  end

  defp notification_comment(_), do: nil

  defp loaded(%Ecto.Association.NotLoaded{}), do: nil
  defp loaded(other), do: other
end
