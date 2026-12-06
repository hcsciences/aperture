defmodule ApertureWeb.Api.Operations do
  @moduledoc """
  The single registry of everything an agent can do.

  Each operation declares a name, an HTTP method and path, the scope it needs,
  a description, a JSON Schema for its parameters and a handler. From this one
  list we derive:

    * the REST API under `/api/v1` (`ApertureWeb.ApiController`)
    * the MCP tools served at `/mcp` (`ApertureWeb.McpController`)
    * the OpenAPI document at `/api/v1/openapi.json`
    * the human/agent docs at `/developers` and `/llms.txt`

  Handlers receive `ctx` (`%{user: user, scope: scope}`) and coerced params with
  string keys, and return `{:ok, data}`, `{:created, data}` or `{:error, reason}`.
  """

  alias Aperture.{Accounts, Media, Posts, Social, Stories, Messaging, Notifications}
  alias ApertureWeb.Api.Serializer, as: S

  defmodule Op do
    @moduledoc false
    defstruct [
      :name,
      :title,
      :method,
      :path,
      :scope,
      :access,
      :description,
      :params,
      :required,
      :handler,
      :group
    ]
  end

  # ── Shared parameter schemas ────────────────────────────────────────

  @username %{type: "string", description: "Username, with or without the leading @."}
  @id %{type: "integer", description: "Numeric ID."}
  @cursor %{type: "string", description: "Opaque cursor from a previous response's next_cursor."}
  @limit %{type: "integer", description: "Max items to return (default 24, max 100)."}
  @display_at %{
    type: "string",
    description:
      "The date and time the content shows as, in ISO 8601 (e.g. 2024-06-01T18:30:00Z or 2024-06-01). " <>
        "A past date backdates it into the timeline; a future date schedules it, keeping it hidden from " <>
        "everyone but you until then. Defaults to now. Values without an offset are read as UTC unless " <>
        "timezone_offset_minutes is given."
  }
  @tz_offset %{
    type: "integer",
    description:
      "Minutes to add to a display_at without an offset to get UTC (JavaScript getTimezoneOffset())."
  }
  @media_item %{
    type: "object",
    description: "An inline media item. Provide exactly one of url or data.",
    properties: %{
      url: %{type: "string", description: "Public http(s) URL of an image or video to fetch."},
      data: %{type: "string", description: "Base64 file contents (a data: URI is also accepted)."},
      alt_text: %{type: "string", description: "Accessibility description."},
      poster_url: %{type: "string", description: "Cover image URL for a video."},
      poster_data: %{type: "string", description: "Cover image for a video, base64."}
    }
  }

  @doc "All operations, in documentation order."
  def all do
    [
      # Account
      op(
        "get_me",
        "Get my account",
        :get,
        "/me",
        "read",
        "Account",
        "Returns the authenticated account, including counts of live and scheduled posts.",
        %{},
        [],
        &get_me/2
      ),
      op(
        "update_profile",
        "Update my profile",
        :patch,
        "/me",
        "write",
        "Account",
        "Edits the authenticated account's public profile.",
        %{
          username: %{type: "string"},
          name: %{type: "string"},
          bio: %{type: "string", description: "Up to 300 characters."},
          website: %{type: "string", description: "http(s) URL."},
          pronouns: %{type: "string"},
          account_type: %{type: "string", enum: Aperture.Accounts.User.account_types()},
          is_private: %{type: "boolean", description: "Private accounts approve followers."},
          hide_like_counts: %{type: "boolean"}
        },
        [],
        &update_profile/2
      ),
      op(
        "set_avatar",
        "Set my profile picture",
        :put,
        "/me/avatar",
        "write",
        "Account",
        "Sets the profile picture from a URL, base64 data, or a multipart `file` upload.",
        %{url: %{type: "string"}, data: %{type: "string", description: "Base64 image."}},
        [],
        &set_avatar/2
      ),
      op(
        "list_close_friends",
        "List my close friends",
        :get,
        "/me/close-friends",
        "read",
        "Account",
        "Accounts on your Close Friends list (they can see close-friends stories).",
        %{},
        [],
        &list_close_friends/2
      ),
      op(
        "list_blocked",
        "List blocked accounts",
        :get,
        "/me/blocked",
        "read",
        "Account",
        "Accounts you have blocked.",
        %{},
        [],
        &list_blocked/2
      ),
      op(
        "delete_account",
        "Delete my account",
        :delete,
        "/me",
        "write",
        "Account",
        "Permanently deletes the signed-in account: its posts, stories, messages and media. " <>
          "Only a signed-in app can do this (not an agent token), within 15 minutes of signing in, " <>
          "and `confirm` must be the account's username. Otherwise it fails with " <>
          "`recent_sign_in_required`: sign in again, then retry.",
        %{confirm: %{type: "string", description: "The account's username, typed to confirm."}},
        ["confirm"],
        &delete_account/2
      ),
      op(
        "register_push",
        "Turn on notifications for this device",
        :put,
        "/me/push",
        "write",
        "Account",
        "For the signed-in Tinroll app only: registers this device's APNs token and a 32-byte " <>
          "key (base64) the app made. Notifications are encrypted with that key before they leave " <>
          "the server, so the push relay and Apple can't read them. Signing the device out removes it.",
        %{
          token: %{type: "string", description: "The APNs device token, in hex."},
          environment: %{type: "string", enum: ["production", "sandbox"]},
          key: %{type: "string", description: "32 random bytes, base64."}
        },
        ["token", "key"],
        &register_push/2
      ),
      op(
        "unregister_push",
        "Turn off notifications for this device",
        :delete,
        "/me/push",
        "write",
        "Account",
        "For the signed-in Tinroll app only: stops notifications to this device.",
        %{},
        [],
        &unregister_push/2
      ),

      # Safety
      op(
        "report",
        "Report",
        :post,
        "/reports",
        "write",
        "Safety",
        "Reports a post, comment, story, message or account to this server's admins. The person " <>
          "reported isn't told who reported them. Reporting the same thing again updates your report.",
        %{
          subject_type: %{type: "string", enum: Aperture.Moderation.Report.subject_types()},
          subject_id: %{
            type: "integer",
            description: "The ID of the post, comment, story, message or account."
          },
          reason: %{type: "string", enum: Aperture.Moderation.Report.reasons()},
          details: %{
            type: "string",
            description: "Anything that helps an admin (up to 1000 characters)."
          }
        },
        ["subject_type", "subject_id", "reason"],
        &report/2
      ),

      # People
      op(
        "get_user",
        "Get a profile",
        :get,
        "/users/:username",
        "read",
        "People",
        "A user's profile plus your relationship with them (following, follow request, blocked, muted...).",
        %{username: @username},
        ["username"],
        &get_user/2
      ),
      op(
        "list_user_posts",
        "List a user's posts",
        :get,
        "/users/:username/posts",
        "read",
        "People",
        "A user's profile grid. tab=posts (default, pinned first), reels or tagged.",
        %{
          username: @username,
          tab: %{type: "string", enum: ["posts", "reels", "tagged"]},
          cursor: @cursor,
          limit: @limit
        },
        ["username"],
        &list_user_posts/2
      ),
      op(
        "list_followers",
        "List followers",
        :get,
        "/users/:username/followers",
        "read",
        "People",
        "Accounts following the user.",
        %{username: @username, limit: @limit, offset: %{type: "integer"}},
        ["username"],
        &list_followers/2
      ),
      op(
        "list_following",
        "List following",
        :get,
        "/users/:username/following",
        "read",
        "People",
        "Accounts the user follows.",
        %{username: @username, limit: @limit, offset: %{type: "integer"}},
        ["username"],
        &list_following/2
      ),
      op(
        "follow_user",
        "Follow",
        :post,
        "/users/:username/follow",
        "write",
        "People",
        "Follows a user. For private accounts this sends a follow request (status \"pending\").",
        %{username: @username},
        ["username"],
        &follow_user/2
      ),
      op(
        "unfollow_user",
        "Unfollow",
        :delete,
        "/users/:username/follow",
        "write",
        "People",
        "Unfollows a user or cancels a pending request.",
        %{username: @username},
        ["username"],
        &unfollow_user/2
      ),
      op(
        "remove_follower",
        "Remove a follower",
        :delete,
        "/users/:username/follower",
        "write",
        "People",
        "Removes the user from your followers.",
        %{username: @username},
        ["username"],
        &remove_follower/2
      ),
      op(
        "favorite_user",
        "Toggle favorite",
        :post,
        "/users/:username/favorite",
        "write",
        "People",
        "Toggles whether a followed account is in your Favorites feed.",
        %{username: @username},
        ["username"],
        &favorite_user/2
      ),
      op(
        "block_user",
        "Block",
        :post,
        "/users/:username/block",
        "write",
        "People",
        "Blocks a user and removes follows in both directions.",
        %{username: @username},
        ["username"],
        &block_user/2
      ),
      op(
        "unblock_user",
        "Unblock",
        :delete,
        "/users/:username/block",
        "write",
        "People",
        "Unblocks a user.",
        %{username: @username},
        ["username"],
        &unblock_user/2
      ),
      op(
        "mute_user",
        "Mute",
        :post,
        "/users/:username/mute",
        "write",
        "People",
        "Hides a user's posts and/or stories from your feed without unfollowing.",
        %{
          username: @username,
          posts: %{type: "boolean", description: "Mute posts (default true)."},
          stories: %{type: "boolean", description: "Mute stories (default true)."}
        },
        ["username"],
        &mute_user/2
      ),
      op(
        "unmute_user",
        "Unmute",
        :delete,
        "/users/:username/mute",
        "write",
        "People",
        "Unmutes a user.",
        %{username: @username},
        ["username"],
        &unmute_user/2
      ),
      op(
        "add_close_friend",
        "Add to close friends",
        :post,
        "/users/:username/close-friend",
        "write",
        "People",
        "Adds a user to your Close Friends list.",
        %{username: @username},
        ["username"],
        &add_close_friend/2
      ),
      op(
        "remove_close_friend",
        "Remove from close friends",
        :delete,
        "/users/:username/close-friend",
        "write",
        "People",
        "Removes a user from your Close Friends list.",
        %{username: @username},
        ["username"],
        &remove_close_friend/2
      ),
      op(
        "list_follow_requests",
        "List follow requests",
        :get,
        "/follow-requests",
        "read",
        "People",
        "Pending requests to follow your private account.",
        %{},
        [],
        &list_follow_requests/2
      ),
      op(
        "accept_follow_request",
        "Accept follow request",
        :post,
        "/follow-requests/:username/accept",
        "write",
        "People",
        "Approves a pending follow request.",
        %{username: @username},
        ["username"],
        &accept_follow_request/2
      ),
      op(
        "decline_follow_request",
        "Decline follow request",
        :post,
        "/follow-requests/:username/decline",
        "write",
        "People",
        "Declines a pending follow request.",
        %{username: @username},
        ["username"],
        &decline_follow_request/2
      ),
      op(
        "get_suggestions",
        "Suggested accounts",
        :get,
        "/suggestions",
        "read",
        "People",
        "Popular accounts you don't follow yet.",
        %{limit: @limit},
        [],
        &get_suggestions/2
      ),

      # Media
      op(
        "upload_media",
        "Upload media",
        :post,
        "/media",
        "write",
        "Media",
        "Uploads an image (JPEG, PNG, WebP, HEIC, AVIF, GIF; up to 30 MB) or video (MP4, MOV, WebM; up to 300 MB). " <>
          "Send a multipart `file`, or JSON with `url` or base64 `data`. Returns a media object whose id you pass " <>
          "to create_post (media_ids) or create_story (media_id). Unattached media is deleted after 24 hours. " <>
          "Images are auto-rotated and stripped of EXIF/GPS metadata.",
        %{
          url: %{type: "string", description: "Public http(s) URL to fetch."},
          data: %{type: "string", description: "Base64 file contents."},
          alt_text: %{type: "string"},
          poster_url: %{type: "string", description: "Video cover image URL."},
          poster_data: %{type: "string", description: "Video cover image, base64."}
        },
        [],
        &upload_media/2
      ),
      op(
        "get_media",
        "Get media",
        :get,
        "/media/:id",
        "read",
        "Media",
        "One of your uploaded media items.",
        %{id: @id},
        ["id"],
        &get_media/2
      ),
      op(
        "get_media_link",
        "Get a temporary media link",
        :post,
        "/media/:id/link",
        "read",
        "Media",
        "Media URLs need your token. When you must hand a file to something that can't send it " <>
          "(for example an image model that fetches URLs), this returns a link that works without a token " <>
          "for 5 minutes. Works for any media you can see. Prefer downloading with your token instead.",
        %{
          id: @id,
          variant: %{
            type: "string",
            enum: ["original", "display", "thumb", "poster"],
            description: "Which rendition (default display; videos: original or poster)."
          }
        },
        ["id"],
        &get_media_link/2
      ),
      op(
        "set_video_cover",
        "Set video cover",
        :post,
        "/media/:id/cover",
        "write",
        "Media",
        "Sets the cover (poster) image of a video you uploaded.",
        %{id: @id, url: %{type: "string"}, data: %{type: "string"}},
        ["id"],
        &set_video_cover/2
      ),

      # Posts
      op(
        "list_my_posts",
        "List my posts",
        :get,
        "/posts",
        "read",
        "Posts",
        "All your posts in any state, newest display date first. Filter by status: live (visible now), " <>
          "scheduled (display date in the future), draft, archived, or published (live + scheduled).",
        %{
          status: %{type: "string", enum: ["live", "scheduled", "published", "draft", "archived"]},
          kind: %{type: "string", enum: ["photo", "carousel", "reel"]},
          from: %{
            type: "string",
            description: "Only posts displayed at or after this ISO 8601 time."
          },
          to: %{
            type: "string",
            description: "Only posts displayed at or before this ISO 8601 time."
          },
          cursor: @cursor,
          limit: @limit
        },
        [],
        &list_my_posts/2
      ),
      op(
        "create_post",
        "Create a post",
        :post,
        "/posts",
        "write",
        "Posts",
        "Publishes a photo, carousel (2–20 items) or reel (one video). Attach media by id (from upload_media) " <>
          "and/or inline via `media`. Choose when it shows with display_at: backdate it to any past date or " <>
          "schedule it for the future. Use status=draft to save without publishing.",
        %{
          media_ids: %{
            type: "array",
            items: %{type: "integer"},
            description: "IDs of media you uploaded, in order."
          },
          media: %{
            type: "array",
            items: @media_item,
            description: "Inline media to fetch/decode and attach (after media_ids)."
          },
          kind: %{
            type: "string",
            enum: ["photo", "carousel", "reel"],
            description: "Inferred from the media when omitted."
          },
          caption: %{
            type: "string",
            description: "Up to 2,200 characters. #hashtags and @mentions are linked."
          },
          location: %{type: "string"},
          audio_name: %{
            type: "string",
            description: "Audio label for reels (defaults to \"Original audio\")."
          },
          display_at: @display_at,
          timezone_offset_minutes: @tz_offset,
          status: %{type: "string", enum: ["published", "draft", "archived"]},
          comments_disabled: %{type: "boolean"},
          hide_like_count: %{type: "boolean"},
          tagged_usernames: %{
            type: "array",
            items: %{type: "string"},
            description: "People to tag."
          },
          alt_texts: %{
            type: "array",
            items: %{type: "string"},
            description: "Alt text per media item, in order."
          }
        },
        [],
        &create_post/2
      ),
      op(
        "get_post",
        "Get a post",
        :get,
        "/posts/:id",
        "read",
        "Posts",
        "A post you can see, with media, counts and your like/save state.",
        %{id: @id},
        ["id"],
        &get_post/2
      ),
      op(
        "update_post",
        "Edit a post",
        :patch,
        "/posts/:id",
        "write",
        "Posts",
        "Edits one of your posts. Changing display_at reschedules or backdates it.",
        %{
          id: @id,
          caption: %{type: "string"},
          location: %{type: "string"},
          audio_name: %{type: "string"},
          display_at: @display_at,
          timezone_offset_minutes: @tz_offset,
          status: %{type: "string", enum: ["published", "draft", "archived"]},
          comments_disabled: %{type: "boolean"},
          hide_like_count: %{type: "boolean"},
          tagged_usernames: %{
            type: "array",
            items: %{type: "string"},
            description: "Replaces the tagged people."
          },
          alt_texts: %{type: "array", items: %{type: "string"}, description: "In media order."},
          media_ids: %{
            type: "array",
            items: %{type: "integer"},
            description:
              "Reorders or trims the post's own photos and videos: list the ids to keep, in order " <>
                "(at least one). Ones left out are deleted. New media can't be added to a post."
          }
        },
        ["id"],
        &update_post/2
      ),
      op(
        "set_post_date",
        "Set a post's date",
        :post,
        "/posts/:id/date",
        "write",
        "Posts",
        "Moves a post to a new display date: a past date backdates it, a future date schedules it.",
        %{id: @id, display_at: @display_at, timezone_offset_minutes: @tz_offset},
        ["id", "display_at"],
        &set_post_date/2
      ),
      op(
        "delete_post",
        "Delete a post",
        :delete,
        "/posts/:id",
        "write",
        "Posts",
        "Permanently deletes one of your posts and its media.",
        %{id: @id},
        ["id"],
        &delete_post/2
      ),
      op(
        "archive_post",
        "Archive a post",
        :post,
        "/posts/:id/archive",
        "write",
        "Posts",
        "Hides a post from your profile without deleting it.",
        %{id: @id},
        ["id"],
        &archive_post/2
      ),
      op(
        "unarchive_post",
        "Unarchive a post",
        :post,
        "/posts/:id/unarchive",
        "write",
        "Posts",
        "Shows an archived post on your profile again.",
        %{id: @id},
        ["id"],
        &unarchive_post/2
      ),
      op(
        "pin_post",
        "Pin a post",
        :post,
        "/posts/:id/pin",
        "write",
        "Posts",
        "Pins a post to the top of your grid (max 3).",
        %{id: @id},
        ["id"],
        &pin_post/2
      ),
      op(
        "unpin_post",
        "Unpin a post",
        :delete,
        "/posts/:id/pin",
        "write",
        "Posts",
        "Unpins a post.",
        %{id: @id},
        ["id"],
        &unpin_post/2
      ),
      op(
        "like_post",
        "Like a post",
        :post,
        "/posts/:id/like",
        "write",
        "Posts",
        "Likes a post.",
        %{id: @id},
        ["id"],
        &like_post/2
      ),
      op(
        "unlike_post",
        "Unlike a post",
        :delete,
        "/posts/:id/like",
        "write",
        "Posts",
        "Removes your like.",
        %{id: @id},
        ["id"],
        &unlike_post/2
      ),
      op(
        "save_post",
        "Save a post",
        :post,
        "/posts/:id/save",
        "write",
        "Posts",
        "Saves a post, optionally into a collection.",
        %{id: @id, collection_id: %{type: "integer"}},
        ["id"],
        &save_post/2
      ),
      op(
        "unsave_post",
        "Unsave a post",
        :delete,
        "/posts/:id/save",
        "write",
        "Posts",
        "Removes a post from your saved items.",
        %{id: @id},
        ["id"],
        &unsave_post/2
      ),
      op(
        "list_post_likes",
        "List likes",
        :get,
        "/posts/:id/likes",
        "read",
        "Posts",
        "Accounts that liked a post.",
        %{id: @id, limit: @limit},
        ["id"],
        &list_post_likes/2
      ),
      op(
        "share_post",
        "Share a post",
        :post,
        "/posts/:id/share",
        "write",
        "Posts",
        "Sends a post to people by direct message (to usernames, or to an existing conversation).",
        %{
          id: @id,
          usernames: %{type: "array", items: %{type: "string"}},
          conversation_id: %{type: "integer"},
          message: %{type: "string"}
        },
        ["id"],
        &share_post/2
      ),

      # Comments
      op(
        "list_comments",
        "List comments",
        :get,
        "/posts/:id/comments",
        "read",
        "Comments",
        "Top-level comments on a post (pinned first, then oldest first), each with its replies.",
        %{id: @id, limit: @limit, offset: %{type: "integer"}},
        ["id"],
        &list_comments/2
      ),
      op(
        "add_comment",
        "Comment",
        :post,
        "/posts/:id/comments",
        "write",
        "Comments",
        "Comments on a post, or replies to a comment with parent_id.",
        %{
          id: @id,
          body: %{type: "string"},
          parent_id: %{type: "integer", description: "Comment to reply to."}
        },
        ["id", "body"],
        &add_comment/2
      ),
      op(
        "delete_comment",
        "Delete a comment",
        :delete,
        "/comments/:id",
        "write",
        "Comments",
        "Deletes your comment, or any comment on your post.",
        %{id: @id},
        ["id"],
        &delete_comment/2
      ),
      op(
        "like_comment",
        "Like a comment",
        :post,
        "/comments/:id/like",
        "write",
        "Comments",
        "Likes a comment.",
        %{id: @id},
        ["id"],
        &like_comment/2
      ),
      op(
        "unlike_comment",
        "Unlike a comment",
        :delete,
        "/comments/:id/like",
        "write",
        "Comments",
        "Removes your like from a comment.",
        %{id: @id},
        ["id"],
        &unlike_comment/2
      ),
      op(
        "pin_comment",
        "Pin/unpin a comment",
        :post,
        "/comments/:id/pin",
        "write",
        "Comments",
        "Toggles pinning a top-level comment on your own post.",
        %{id: @id},
        ["id"],
        &pin_comment/2
      ),

      # Discover
      op(
        "get_feed",
        "Home feed",
        :get,
        "/feed",
        "read",
        "Discover",
        "Posts from accounts you follow and your own, newest display date first.",
        %{cursor: @cursor, limit: @limit, favorites_only: %{type: "boolean"}},
        [],
        &get_feed/2
      ),
      op(
        "get_explore",
        "Explore",
        :get,
        "/explore",
        "read",
        "Discover",
        "Popular posts from accounts you can see.",
        %{limit: @limit, offset: %{type: "integer"}},
        [],
        &get_explore/2
      ),
      op(
        "get_reels",
        "Reels",
        :get,
        "/reels",
        "read",
        "Discover",
        "The reels feed.",
        %{cursor: @cursor, limit: @limit},
        [],
        &get_reels/2
      ),
      op(
        "search",
        "Search",
        :get,
        "/search",
        "read",
        "Discover",
        "Searches accounts, hashtags and locations.",
        %{
          q: %{type: "string"},
          type: %{type: "string", enum: ["all", "users", "hashtags", "locations"]}
        },
        ["q"],
        &search/2
      ),
      op(
        "get_hashtag",
        "Hashtag posts",
        :get,
        "/tags/:name",
        "read",
        "Discover",
        "Posts with a hashtag. sort=recent (default) or top.",
        %{
          name: %{type: "string"},
          sort: %{type: "string", enum: ["recent", "top"]},
          cursor: @cursor,
          limit: @limit
        },
        ["name"],
        &get_hashtag/2
      ),
      op(
        "get_location",
        "Location posts",
        :get,
        "/locations/:name",
        "read",
        "Discover",
        "Posts tagged with a location.",
        %{name: %{type: "string"}, cursor: @cursor, limit: @limit},
        ["name"],
        &get_location/2
      ),
      op(
        "get_content_calendar",
        "My content calendar",
        :get,
        "/calendar",
        "read",
        "Discover",
        "Your posts and stories ordered by display date within a window, including scheduled and backdated items.",
        %{
          from: %{type: "string", description: "ISO 8601 start (default 30 days ago)."},
          to: %{type: "string", description: "ISO 8601 end (default 60 days ahead)."}
        },
        [],
        &get_content_calendar/2
      ),

      # Saved
      op(
        "list_saved",
        "List saved posts",
        :get,
        "/saved",
        "read",
        "Saved",
        "Your saved posts, optionally in one collection.",
        %{collection_id: %{type: "integer"}},
        [],
        &list_saved/2
      ),
      op(
        "list_collections",
        "List collections",
        :get,
        "/collections",
        "read",
        "Saved",
        "Your saved-post collections.",
        %{},
        [],
        &list_collections/2
      ),
      op(
        "create_collection",
        "Create collection",
        :post,
        "/collections",
        "write",
        "Saved",
        "Creates a saved-post collection.",
        %{name: %{type: "string"}},
        ["name"],
        &create_collection/2
      ),
      op(
        "rename_collection",
        "Rename collection",
        :patch,
        "/collections/:id",
        "write",
        "Saved",
        "Renames a collection.",
        %{id: @id, name: %{type: "string"}},
        ["id", "name"],
        &rename_collection/2
      ),
      op(
        "delete_collection",
        "Delete collection",
        :delete,
        "/collections/:id",
        "write",
        "Saved",
        "Deletes a collection (saved posts stay saved).",
        %{id: @id},
        ["id"],
        &delete_collection/2
      ),

      # Stories
      op(
        "get_story_tray",
        "Stories tray",
        :get,
        "/stories",
        "read",
        "Stories",
        "Accounts with active stories you can see (you first, then unseen), like the tray at the top of the app.",
        %{},
        [],
        &get_story_tray/2
      ),
      op(
        "create_story",
        "Post a story",
        :post,
        "/stories",
        "write",
        "Stories",
        "Posts a story from one image or video (media_id from upload_media, or inline url/data). Stories are " <>
          "visible for 24 hours from display_at; schedule one for later or backdate it into your archive.",
        %{
          media_id: %{type: "integer"},
          url: %{type: "string", description: "Inline media URL (instead of media_id)."},
          data: %{type: "string", description: "Inline base64 media (instead of media_id)."},
          caption: %{type: "string"},
          link_url: %{type: "string", description: "Link sticker URL."},
          audience: %{type: "string", enum: ["everyone", "close_friends"]},
          display_at: @display_at,
          timezone_offset_minutes: @tz_offset
        },
        [],
        &create_story/2
      ),
      op(
        "list_story_archive",
        "My story archive",
        :get,
        "/stories/archive",
        "read",
        "Stories",
        "Every story you've posted (active, expired, scheduled), newest first. Use these ids for highlights.",
        %{limit: @limit},
        [],
        &list_story_archive/2
      ),
      op(
        "list_user_stories",
        "A user's stories",
        :get,
        "/users/:username/stories",
        "read",
        "Stories",
        "A user's active stories that you can see.",
        %{username: @username},
        ["username"],
        &list_user_stories/2
      ),
      op(
        "update_story",
        "Edit a story",
        :patch,
        "/stories/:id",
        "write",
        "Stories",
        "Edits one of your stories (caption, link, audience, display date).",
        %{
          id: @id,
          caption: %{type: "string"},
          link_url: %{type: "string"},
          audience: %{type: "string", enum: ["everyone", "close_friends"]},
          display_at: @display_at,
          timezone_offset_minutes: @tz_offset
        },
        ["id"],
        &update_story/2
      ),
      op(
        "delete_story",
        "Delete a story",
        :delete,
        "/stories/:id",
        "write",
        "Stories",
        "Deletes one of your stories.",
        %{id: @id},
        ["id"],
        &delete_story/2
      ),
      op(
        "view_story",
        "Mark story seen",
        :post,
        "/stories/:id/view",
        "write",
        "Stories",
        "Marks a story as seen.",
        %{id: @id},
        ["id"],
        &view_story/2
      ),
      op(
        "get_story_viewers",
        "Story viewers",
        :get,
        "/stories/:id/viewers",
        "read",
        "Stories",
        "Who viewed one of your stories, and their reactions.",
        %{id: @id},
        ["id"],
        &get_story_viewers/2
      ),
      op(
        "react_to_story",
        "React to a story",
        :post,
        "/stories/:id/react",
        "write",
        "Stories",
        "Sends an emoji reaction to a story (delivered as a direct message).",
        %{id: @id, emoji: %{type: "string"}},
        ["id", "emoji"],
        &react_to_story/2
      ),
      op(
        "reply_to_story",
        "Reply to a story",
        :post,
        "/stories/:id/reply",
        "write",
        "Stories",
        "Replies to a story by direct message.",
        %{id: @id, text: %{type: "string"}},
        ["id", "text"],
        &reply_to_story/2
      ),

      # Highlights
      op(
        "list_highlights",
        "A user's highlights",
        :get,
        "/users/:username/highlights",
        "read",
        "Highlights",
        "Story highlights shown on a profile.",
        %{username: @username},
        ["username"],
        &list_highlights/2
      ),
      op(
        "get_highlight",
        "Get a highlight",
        :get,
        "/highlights/:id",
        "read",
        "Highlights",
        "A highlight and its stories.",
        %{id: @id},
        ["id"],
        &get_highlight/2
      ),
      op(
        "create_highlight",
        "Create a highlight",
        :post,
        "/highlights",
        "write",
        "Highlights",
        "Collects stories from your archive into a profile highlight.",
        %{
          title: %{type: "string", description: "Up to 32 characters."},
          story_ids: %{type: "array", items: %{type: "integer"}},
          cover_media_id: %{type: "integer"}
        },
        ["title", "story_ids"],
        &create_highlight/2
      ),
      op(
        "update_highlight",
        "Edit a highlight",
        :patch,
        "/highlights/:id",
        "write",
        "Highlights",
        "Renames a highlight, changes its cover, or adds/removes stories.",
        %{
          id: @id,
          title: %{type: "string"},
          cover_media_id: %{type: "integer"},
          add_story_ids: %{type: "array", items: %{type: "integer"}},
          remove_story_ids: %{type: "array", items: %{type: "integer"}}
        },
        ["id"],
        &update_highlight/2
      ),
      op(
        "delete_highlight",
        "Delete a highlight",
        :delete,
        "/highlights/:id",
        "write",
        "Highlights",
        "Deletes a highlight (the stories stay in your archive).",
        %{id: @id},
        ["id"],
        &delete_highlight/2
      ),

      # Messages
      op(
        "list_conversations",
        "List conversations",
        :get,
        "/conversations",
        "read",
        "Messages",
        "Your direct message threads, most recent first.",
        %{limit: @limit},
        [],
        &list_conversations/2
      ),
      op(
        "start_conversation",
        "Start a conversation",
        :post,
        "/conversations",
        "write",
        "Messages",
        "Opens a 1:1 thread (one username) or creates a group (2+ usernames), optionally sending a first message.",
        %{
          usernames: %{type: "array", items: %{type: "string"}},
          title: %{type: "string", description: "Group name."},
          message: %{type: "string"}
        },
        ["usernames"],
        &start_conversation/2
      ),
      op(
        "get_messages",
        "Read messages",
        :get,
        "/conversations/:id/messages",
        "read",
        "Messages",
        "Messages in a conversation, oldest first. Page back with before_id.",
        %{id: @id, before_id: %{type: "integer"}, limit: @limit},
        ["id"],
        &get_messages/2
      ),
      op(
        "send_message",
        "Send a message",
        :post,
        "/conversations/:id/messages",
        "write",
        "Messages",
        "Sends a message to a conversation (text, a shared post, and/or an uploaded media item).",
        %{
          id: @id,
          body: %{type: "string"},
          shared_post_id: %{type: "integer"},
          media_id: %{type: "integer"}
        },
        ["id"],
        &send_message/2
      ),
      op(
        "send_direct_message",
        "Message a user",
        :post,
        "/users/:username/message",
        "write",
        "Messages",
        "Sends a direct message to a user, creating the thread if needed.",
        %{username: @username, body: %{type: "string"}},
        ["username", "body"],
        &send_direct_message/2
      ),
      op(
        "mark_conversation_read",
        "Mark conversation read",
        :post,
        "/conversations/:id/read",
        "write",
        "Messages",
        "Marks a conversation as read.",
        %{id: @id},
        ["id"],
        &mark_conversation_read/2
      ),
      op(
        "react_to_message",
        "React to a message",
        :post,
        "/messages/:id/react",
        "write",
        "Messages",
        "Toggles an emoji reaction (default ❤️) on a message.",
        %{id: @id, emoji: %{type: "string"}},
        ["id"],
        &react_to_message/2
      ),
      op(
        "unsend_message",
        "Unsend a message",
        :delete,
        "/messages/:id",
        "write",
        "Messages",
        "Deletes a message you sent.",
        %{id: @id},
        ["id"],
        &unsend_message/2
      ),

      # Activity
      op(
        "list_notifications",
        "Activity",
        :get,
        "/notifications",
        "read",
        "Activity",
        "Your notifications (likes, comments, replies, follows, mentions, tags...), newest first. " <>
          "Comment, reply and mention notifications include the comment's text. To catch up on what's " <>
          "new since you last looked, pass after_id (the last id you handled): you get newer ones oldest " <>
          "first, so page forward with the last id of each page.",
        %{
          unread_only: %{type: "boolean"},
          limit: @limit,
          before_id: %{type: "integer", description: "Older than this id (paging back)."},
          after_id: %{
            type: "integer",
            description: "Newer than this id, oldest first (catching up)."
          }
        },
        [],
        &list_notifications/2
      ),
      op(
        "mark_notifications_read",
        "Mark activity read",
        :post,
        "/notifications/read",
        "write",
        "Activity",
        "Marks notifications as read: all of them, or only those up to up_to_id (the newest one you " <>
          "handled), so anything that arrived since stays unread.",
        %{up_to_id: %{type: "integer"}},
        [],
        &mark_notifications_read/2
      )
    ]
  end

  defp op(name, title, method, path, access, group, description, params, required, handler) do
    %Op{
      name: name,
      title: title,
      method: method,
      path: path,
      scope: token_scope(name, group, access),
      access: access,
      group: group,
      description: description,
      params: params,
      required: required,
      handler: handler
    }
  end

  # Sharing a post and replying to or reacting to a story all send a DM.
  @sends_message ~w(share_post react_to_story reply_to_story)

  defp token_scope(_name, "Messages", "read"), do: "messages:read"
  defp token_scope(_name, "Messages", "write"), do: "messages:write"
  defp token_scope(_name, "Activity", _), do: "notifications:read"
  defp token_scope(name, _group, "write") when name in @sends_message, do: "messages:write"
  defp token_scope(_name, "Account", "write"), do: "account:write"
  defp token_scope(_name, "People", "write"), do: "social:write"
  defp token_scope(_name, _group, "read"), do: "content:read"
  defp token_scope(_name, _group, "write"), do: "content:write"

  def get(name), do: Enum.find(all(), &(&1.name == name))

  @doc "JSON Schema for an operation's input."
  def input_schema(%Op{params: params, required: required}) do
    %{type: "object", properties: params, required: required, additionalProperties: false}
  end

  @doc "Validates required params and coerces types according to the schema."
  def cast_params(%Op{params: schema, required: required}, raw) do
    raw = Map.new(raw, fn {k, v} -> {to_string(k), v} end)

    {cast, errors} =
      Enum.reduce(schema, {%{}, %{}}, fn {key, spec}, {acc, errs} ->
        key = to_string(key)

        case Map.fetch(raw, key) do
          {:ok, value} when value not in [nil, ""] ->
            case coerce(value, spec) do
              {:ok, v} -> {Map.put(acc, key, v), errs}
              :error -> {acc, Map.put(errs, key, ["must be #{describe_type(spec)}"])}
            end

          _ ->
            {acc, errs}
        end
      end)

    # Keep multipart uploads even though they're not in the JSON schema.
    cast =
      if match?(%Plug.Upload{}, raw["file"]), do: Map.put(cast, "file", raw["file"]), else: cast

    missing = for r <- required, not Map.has_key?(cast, r), into: %{}, do: {r, ["is required"]}
    errors = Map.merge(errors, missing)

    if errors == %{}, do: {:ok, cast}, else: {:error, {:invalid_params, errors}}
  end

  defp coerce(v, %{type: "string"} = spec) when is_binary(v) do
    if spec[:enum] && v not in spec[:enum], do: :error, else: {:ok, v}
  end

  defp coerce(v, %{type: "string"}) when is_number(v), do: {:ok, to_string(v)}
  defp coerce(v, %{type: "integer"}) when is_integer(v), do: {:ok, v}

  defp coerce(v, %{type: "integer"}) when is_binary(v) do
    case Integer.parse(v) do
      {i, ""} -> {:ok, i}
      _ -> :error
    end
  end

  defp coerce(v, %{type: "boolean"}) when is_boolean(v), do: {:ok, v}
  defp coerce(v, %{type: "boolean"}) when v in ["true", "1", "on", "yes"], do: {:ok, true}
  defp coerce(v, %{type: "boolean"}) when v in ["false", "0", "off", "no"], do: {:ok, false}

  defp coerce(v, %{type: "array"} = spec) when is_binary(v),
    do: coerce(String.split(v, ",", trim: true), spec)

  defp coerce(v, %{type: "array", items: item}) when is_list(v) do
    Enum.reduce_while(v, {:ok, []}, fn x, {:ok, acc} ->
      case coerce(x, item) do
        {:ok, c} -> {:cont, {:ok, acc ++ [c]}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp coerce(v, %{type: "object"}) when is_map(v),
    do: {:ok, Map.new(v, fn {k, val} -> {to_string(k), val} end)}

  defp coerce(_v, _spec), do: :error

  defp describe_type(%{type: "array", items: %{type: t}}), do: "a list of #{t}s"
  defp describe_type(%{enum: enum}), do: "one of: " <> Enum.join(enum, ", ")
  defp describe_type(%{type: t}), do: "a valid #{t}"

  ## ── Helpers ──────────────────────────────────────────────────────────

  defp user!(username, fun) do
    case Accounts.get_user_by_username(username) do
      nil -> {:error, :not_found}
      u -> fun.(u)
    end
  end

  defp visible_user!(ctx, username, fun) do
    user!(username, fn u ->
      if Social.blocked_between?(ctx.user.id, u.id), do: {:error, :not_found}, else: fun.(u)
    end)
  end

  defp post!(ctx, id, fun) do
    case Posts.get_visible_post(ctx.user, id) do
      {:ok, p} -> fun.(p)
      e -> e
    end
  end

  defp own_post!(ctx, id, fun) do
    case Posts.get_own_post(ctx.user, id) do
      {:ok, p} -> fun.(p)
      e -> e
    end
  end

  defp comment!(ctx, id, fun) do
    with %Aperture.Posts.Comment{} = c <- Posts.get_comment(id),
         {:ok, _post} <- Posts.get_visible_post(ctx.user, c.post_id) do
      fun.(c)
    else
      _ -> {:error, :not_found}
    end
  end

  defp story!(ctx, id, fun) do
    with %Aperture.Stories.Story{} = s <- Stories.get_story(id),
         true <- Social.can_view_content?(ctx.user, s.user),
         true <- s.user_id == ctx.user.id or Aperture.Stories.Story.active?(s),
         true <-
           s.audience == "everyone" or s.user_id == ctx.user.id or
             Social.close_friend?(s.user, ctx.user) do
      fun.(s)
    else
      _ -> {:error, :not_found}
    end
  end

  defp convo!(ctx, id, fun) do
    case Messaging.get_conversation(ctx.user, id) do
      {:ok, c} -> fun.(c)
      e -> e
    end
  end

  defp post_json(ctx, {:ok, p}),
    do: {:ok, S.post(Posts.get_post!(p.id) |> Posts.put_viewer_state(ctx.user), ctx.user)}

  defp post_json(_ctx, other), do: other

  defp users_json(users), do: {:ok, %{data: Enum.map(users, &S.user_summary/1)}}

  defp opts(params, keys) do
    for k <- keys, Map.has_key?(params, to_string(k)), do: {k, params[to_string(k)]}
  end

  defp ingest_inline(user, item) do
    source =
      cond do
        match?(%Plug.Upload{}, item["file"]) -> {:file, item["file"].path}
        is_binary(item["url"]) -> {:url, item["url"]}
        is_binary(item["data"]) -> {:base64, item["data"]}
        true -> nil
      end

    poster =
      cond do
        is_binary(item["poster_url"]) -> {:url, item["poster_url"]}
        is_binary(item["poster_data"]) -> {:base64, item["poster_data"]}
        true -> nil
      end

    if source,
      do: Media.ingest(user, source, alt_text: item["alt_text"], poster: poster),
      else: {:error, "provide a file, url or base64 data"}
  end

  defp parse_time(nil, default), do: default

  defp parse_time(value, default) do
    case Posts.parse_datetime(value, nil) do
      {:ok, dt} -> dt
      :error -> default
    end
  end

  ## ── Account ──────────────────────────────────────────────────────────

  def get_me(ctx, _p), do: {:ok, full_me(ctx, Accounts.get_user!(ctx.user.id))}

  # Every endpoint that answers with "me" (get, profile edit, avatar) gives the same shape, so
  # clients decode one type.
  defp full_me(ctx, u) do
    S.me(u, %{
      posts_count: Posts.count_visible_posts(u),
      scheduled_posts_count: Posts.count_scheduled(u),
      pending_follow_requests: Social.pending_requests_count(u),
      unread_notifications: Notifications.unread_count(u),
      unread_conversations: Messaging.unread_count(u),
      token_scopes: ctx.scope.scopes
    })
  end

  def update_profile(ctx, p) do
    with {:ok, u} <- Accounts.update_user_profile(ctx.user, p), do: {:ok, full_me(ctx, u)}
  end

  def set_avatar(ctx, p) do
    case ingest_source(p) do
      nil ->
        {:error, "provide a file, url or base64 data"}

      source ->
        with {:ok, u} <- Accounts.update_user_avatar(ctx.user, source), do: {:ok, full_me(ctx, u)}
    end
  end

  defp ingest_source(p) do
    cond do
      match?(%Plug.Upload{}, p["file"]) -> {:file, p["file"].path}
      is_binary(p["url"]) -> {:url, p["url"]}
      is_binary(p["data"]) -> {:base64, p["data"]}
      true -> nil
    end
  end

  @reauth_window_seconds 15 * 60

  def delete_account(%{scope: %{device: %{inserted_at: signed_in_at}}} = ctx, %{"confirm" => c}) do
    cond do
      DateTime.diff(DateTime.utc_now(), signed_in_at) > @reauth_window_seconds ->
        {:error, :recent_sign_in_required}

      String.downcase(String.trim(c)) != String.downcase(ctx.user.username) ->
        {:error, "Type your username exactly to confirm."}

      true ->
        {:ok, _} = Accounts.delete_user(ctx.user)
        {:ok, %{deleted: true}}
    end
  end

  def delete_account(_ctx, _params),
    do: {:error, "Only the Tinroll app or the website can delete an account, not an agent token."}

  def register_push(%{scope: %{device: %{} = grant}} = ctx, params) do
    with {:ok, key} <- Base.decode64(params["key"] || "") |> ok_or("key must be base64"),
         {:ok, _} <-
           Aperture.Push.subscribe(ctx.user, grant, %{
             "token" => params["token"],
             "environment" => params["environment"] || "production",
             "key" => key
           }) do
      {:ok, %{enabled: true}}
    end
  end

  def register_push(_ctx, _params),
    do: {:error, "Only the Tinroll app can turn on notifications."}

  def unregister_push(%{scope: %{device: %{} = grant}}, _params) do
    Aperture.Push.unsubscribe(grant)
    {:ok, %{enabled: false}}
  end

  def unregister_push(_ctx, _params), do: {:ok, %{enabled: false}}

  defp ok_or({:ok, v}, _), do: {:ok, v}
  defp ok_or(_, message), do: {:error, message}

  def report(ctx, params) do
    with {:ok, r} <- Aperture.Moderation.report(ctx.user, params) do
      {:created, %{id: r.id, status: r.status}}
    end
  end

  def list_close_friends(ctx, _), do: users_json(Social.list_close_friends(ctx.user))
  def list_blocked(ctx, _), do: users_json(Social.list_blocked(ctx.user))

  ## ── People ───────────────────────────────────────────────────────────

  # The person who blocked someone still sees their profile (to unblock it), with no posts;
  # the person blocked sees nothing.
  def get_user(ctx, %{"username" => name}) do
    user!(name, fn u ->
      if Social.blocking?(u, ctx.user), do: {:error, :not_found}, else: profile_json(ctx, u)
    end)
  end

  defp profile_json(ctx, u) do
    viewer = ctx.user
    can_view = Social.can_view_content?(viewer, u)
    mute = Social.get_mute(viewer, u)

    {:ok,
     S.user(u, %{
       posts_count: Posts.count_visible_posts(u),
       can_view_content: can_view,
       has_active_story: Stories.has_active_stories?(viewer, u),
       highlights_count: length(Stories.list_highlights(viewer, u)),
       relationship: %{
         follow_status: Social.follow_status(viewer, u),
         follows_you: viewer.id != u.id and Social.follows_you?(viewer, u),
         blocking: Social.blocking?(viewer, u),
         muted_posts: (mute && mute.mute_posts) || false,
         muted_stories: (mute && mute.mute_stories) || false,
         is_close_friend: Social.close_friend?(viewer, u),
         is_favorite: viewer.id != u.id and Social.favorite?(viewer, u)
       }
     })}
  end

  def list_user_posts(ctx, %{"username" => name} = p) do
    visible_user!(ctx, name, fn u ->
      tab =
        case p["tab"] do
          "reels" -> :reels
          "tagged" -> :tagged
          _ -> :posts
        end

      if Social.can_view_content?(ctx.user, u) do
        {:ok,
         S.posts_page(
           Posts.list_profile_posts(ctx.user, u, tab, opts(p, [:cursor, :limit])),
           ctx.user
         )}
      else
        {:error, "this account is private; follow it to see its posts"}
      end
    end)
  end

  def list_followers(ctx, %{"username" => name} = p) do
    visible_user!(ctx, name, fn u ->
      if Social.can_view_content?(ctx.user, u),
        do: users_json(Social.list_followers(u, opts(p, [:limit, :offset]))),
        else: {:error, "this account is private"}
    end)
  end

  def list_following(ctx, %{"username" => name} = p) do
    visible_user!(ctx, name, fn u ->
      if Social.can_view_content?(ctx.user, u),
        do: users_json(Social.list_following(u, opts(p, [:limit, :offset]))),
        else: {:error, "this account is private"}
    end)
  end

  def follow_user(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, f} <- Social.follow(ctx.user, u),
           do: {:ok, %{username: u.username, status: f.status}}
    end)
  end

  def unfollow_user(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, _} <- Social.unfollow(ctx.user, u),
           do: {:ok, %{username: u.username, status: "none"}}
    end)
  end

  def remove_follower(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, _} <- Social.remove_follower(ctx.user, u),
           do: {:ok, %{username: u.username, removed: true}}
    end)
  end

  def favorite_user(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, f} <- Social.toggle_favorite(ctx.user, u),
           do: {:ok, %{username: u.username, favorite: f.favorite}}
    end)
  end

  def block_user(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, _} <- Social.block(ctx.user, u),
           do: {:ok, %{username: u.username, blocked: true}}
    end)
  end

  def unblock_user(ctx, %{"username" => n}) do
    user!(n, fn u ->
      Social.unblock(ctx.user, u)
      {:ok, %{username: u.username, blocked: false}}
    end)
  end

  def mute_user(ctx, %{"username" => n} = p) do
    user!(n, fn u ->
      with {:ok, m} <-
             Social.mute(ctx.user, u,
               posts: Map.get(p, "posts", true),
               stories: Map.get(p, "stories", true)
             ) do
        {:ok, %{username: u.username, muted_posts: m.mute_posts, muted_stories: m.mute_stories}}
      end
    end)
  end

  def unmute_user(ctx, %{"username" => n}) do
    user!(n, fn u ->
      Social.unmute(ctx.user, u)
      {:ok, %{username: u.username, muted_posts: false, muted_stories: false}}
    end)
  end

  def add_close_friend(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, _} <- Social.add_close_friend(ctx.user, u),
           do: {:ok, %{username: u.username, is_close_friend: true}}
    end)
  end

  def remove_close_friend(ctx, %{"username" => n}) do
    user!(n, fn u ->
      Social.remove_close_friend(ctx.user, u)
      {:ok, %{username: u.username, is_close_friend: false}}
    end)
  end

  def list_follow_requests(ctx, _), do: users_json(Social.list_follow_requests(ctx.user))

  def accept_follow_request(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, _} <- Social.accept_request(ctx.user, u),
           do: {:ok, %{username: u.username, status: "accepted"}}
    end)
  end

  def decline_follow_request(ctx, %{"username" => n}) do
    user!(n, fn u ->
      with {:ok, _} <- Social.decline_request(ctx.user, u),
           do: {:ok, %{username: u.username, status: "declined"}}
    end)
  end

  def get_suggestions(ctx, p),
    do: users_json(Accounts.suggested_users(ctx.user, p["limit"] || 10))

  ## ── Media ────────────────────────────────────────────────────────────

  def upload_media(ctx, p) do
    with {:ok, asset} <- ingest_inline(ctx.user, p), do: {:created, S.media(asset)}
  end

  def get_media(ctx, %{"id" => id}) do
    case Media.get_user_asset(ctx.user, id) do
      nil -> {:error, :not_found}
      a -> {:ok, S.media(a)}
    end
  end

  def get_media_link(ctx, %{"id" => id} = p) do
    with %Media.Asset{} = asset <- Aperture.Repo.get(Media.Asset, id) || {:error, :not_found},
         {:ok, needed} <- Media.authorize(ctx.user, {:asset, asset}) |> or_not_found(),
         true <-
           Aperture.Accounts.Scope.allows?(ctx.scope, needed) ||
             {:error, :not_found},
         path when is_binary(path) <- variant_path(asset, p["variant"]) || {:error, :not_found} do
      {:ok,
       %{
         url: ApertureWeb.MediaController.signed_url(path),
         expires_in: ApertureWeb.MediaController.link_max_age()
       }}
    end
  end

  defp or_not_found({:ok, _} = ok), do: ok
  defp or_not_found(_), do: {:error, :not_found}

  defp variant_path(a, "original"), do: a.path
  defp variant_path(a, "thumb"), do: a.thumb_path
  defp variant_path(a, "poster"), do: a.poster_path
  defp variant_path(%{kind: "video"} = a, _), do: a.path
  defp variant_path(a, _), do: a.display_path || a.path

  def set_video_cover(ctx, %{"id" => id} = p) do
    with %Media.Asset{kind: "video"} = a <-
           Media.get_user_asset(ctx.user, id) || {:error, :not_found},
         source when not is_nil(source) <-
           ingest_source(p) || {:error, "provide a file, url or base64 data"},
         {:ok, a} <- Media.set_video_poster(a, source) do
      {:ok, S.media(a)}
    else
      %Media.Asset{} -> {:error, "media is not a video"}
      e -> e
    end
  end

  ## ── Posts ────────────────────────────────────────────────────────────

  def list_my_posts(ctx, p) do
    o =
      opts(p, [:status, :kind, :cursor, :limit])
      |> Keyword.merge(
        Enum.reject(
          [from: parse_time(p["from"], nil), to: parse_time(p["to"], nil)],
          &is_nil(elem(&1, 1))
        )
      )

    {:ok, S.posts_page(Posts.list_own_posts(ctx.user, o), ctx.user)}
  end

  def create_post(ctx, p) do
    inline = p["media"] || []

    inline =
      if match?(%Plug.Upload{}, p["file"]), do: [%{"file" => p["file"]} | inline], else: inline

    ingested =
      Enum.reduce_while(inline, {:ok, []}, fn item, {:ok, acc} ->
        case ingest_inline(ctx.user, item) do
          {:ok, a} ->
            {:cont, {:ok, acc ++ [a]}}

          {:error, reason} ->
            {:halt, {:error, "media #{length(acc) + 1}: #{inspect_reason(reason)}"}}
        end
      end)

    with {:ok, assets} <- ingested do
      attrs =
        p
        |> Map.drop(["media", "file"])
        |> Map.put("media_ids", (p["media_ids"] || []) ++ Enum.map(assets, & &1.id))
        |> Map.put_new("audio_name", if(p["kind"] == "reel", do: "Original audio"))

      case Posts.create_post(ctx.user, attrs) do
        {:ok, post} ->
          {:created, S.post(post, ctx.user)}

        error ->
          Enum.each(assets, &Media.delete_asset/1)
          error
      end
    end
  end

  defp inspect_reason(r) when is_binary(r), do: r
  defp inspect_reason(r), do: inspect(r)

  def get_post(ctx, %{"id" => id}), do: post!(ctx, id, &{:ok, S.post(&1, ctx.user)})

  def update_post(ctx, %{"id" => id} = p) do
    own_post!(ctx, id, fn post ->
      post_json(ctx, Posts.update_post(ctx.user, post, Map.delete(p, "id")))
    end)
  end

  def set_post_date(ctx, %{"id" => id} = p) do
    own_post!(ctx, id, fn post ->
      post_json(
        ctx,
        Posts.update_post(ctx.user, post, Map.take(p, ["display_at", "timezone_offset_minutes"]))
      )
    end)
  end

  def delete_post(ctx, %{"id" => id}) do
    own_post!(ctx, id, fn post ->
      with {:ok, _} <- Posts.delete_post(ctx.user, post), do: {:ok, %{id: post.id, deleted: true}}
    end)
  end

  def archive_post(ctx, %{"id" => id}),
    do: own_post!(ctx, id, &post_json(ctx, Posts.archive_post(ctx.user, &1)))

  def unarchive_post(ctx, %{"id" => id}),
    do: own_post!(ctx, id, &post_json(ctx, Posts.unarchive_post(ctx.user, &1)))

  def pin_post(ctx, %{"id" => id}),
    do: own_post!(ctx, id, &post_json(ctx, Posts.pin_post(ctx.user, &1)))

  def unpin_post(ctx, %{"id" => id}),
    do: own_post!(ctx, id, &post_json(ctx, Posts.unpin_post(ctx.user, &1)))

  def like_post(ctx, %{"id" => id}),
    do: post!(ctx, id, &post_json(ctx, Posts.like_post(ctx.user, &1)))

  def unlike_post(ctx, %{"id" => id}),
    do: post!(ctx, id, &post_json(ctx, Posts.unlike_post(ctx.user, &1)))

  def save_post(ctx, %{"id" => id} = p),
    do: post!(ctx, id, &post_json(ctx, Posts.save_post(ctx.user, &1, p["collection_id"])))

  def unsave_post(ctx, %{"id" => id}),
    do: post!(ctx, id, &post_json(ctx, Posts.unsave_post(ctx.user, &1)))

  def list_post_likes(ctx, %{"id" => id} = p) do
    post!(ctx, id, fn post ->
      if post.hide_like_count and post.user_id != ctx.user.id,
        do: {:error, "the author has hidden likes on this post"},
        else: users_json(Posts.list_likers(post, opts(p, [:limit])))
    end)
  end

  def share_post(ctx, %{"id" => id} = p) do
    post!(ctx, id, fn post ->
      targets =
        cond do
          p["conversation_id"] ->
            with {:ok, c} <- Messaging.get_conversation(ctx.user, p["conversation_id"]),
                 do: {:ok, [c]}

          p["usernames"] ->
            p["usernames"]
            |> Accounts.list_users_by_usernames()
            |> Enum.reduce_while({:ok, []}, fn u, {:ok, acc} ->
              case Messaging.get_or_create_direct(ctx.user, u) do
                {:ok, c} -> {:cont, {:ok, [c | acc]}}
                _ -> {:cont, {:ok, acc}}
              end
            end)

          true ->
            {:error, "provide usernames or conversation_id"}
        end

      with {:ok, convos} <- targets do
        sent =
          for c <- convos,
              match?({:ok, _}, Messaging.share_post(ctx.user, c, post.id, p["message"])),
              do: c.id

        {:ok, %{post_id: post.id, conversation_ids: sent}}
      end
    end)
  end

  ## ── Comments ─────────────────────────────────────────────────────────

  def list_comments(ctx, %{"id" => id} = p) do
    post!(ctx, id, fn post ->
      {:ok,
       %{
         data:
           Enum.map(Posts.list_comments(post, ctx.user, opts(p, [:limit, :offset])), &S.comment/1)
       }}
    end)
  end

  def add_comment(ctx, %{"id" => id} = p) do
    post!(ctx, id, fn post ->
      with {:ok, c} <- Posts.add_comment(ctx.user, post, Map.take(p, ["body", "parent_id"])),
           do: {:created, S.comment(c)}
    end)
  end

  def delete_comment(ctx, %{"id" => id}) do
    comment!(ctx, id, fn c ->
      with {:ok, _} <- Posts.delete_comment(ctx.user, c), do: {:ok, %{id: c.id, deleted: true}}
    end)
  end

  def like_comment(ctx, %{"id" => id}) do
    comment!(ctx, id, fn c ->
      with {:ok, c} <- Posts.like_comment(ctx.user, c),
           do: {:ok, S.comment(Aperture.Repo.preload(c, [:user, :replies]))}
    end)
  end

  def unlike_comment(ctx, %{"id" => id}) do
    comment!(ctx, id, fn c ->
      with {:ok, c} <- Posts.unlike_comment(ctx.user, c),
           do: {:ok, S.comment(Aperture.Repo.preload(c, [:user, :replies]))}
    end)
  end

  def pin_comment(ctx, %{"id" => id}) do
    comment!(ctx, id, fn c ->
      with {:ok, c} <- Posts.toggle_pin_comment(ctx.user, c),
           do: {:ok, S.comment(Aperture.Repo.preload(c, [:user, :replies]))}
    end)
  end

  ## ── Discover ─────────────────────────────────────────────────────────

  def get_feed(ctx, p),
    do:
      {:ok,
       S.posts_page(Posts.feed(ctx.user, opts(p, [:cursor, :limit, :favorites_only])), ctx.user)}

  def get_explore(ctx, p) do
    {:ok,
     %{data: Enum.map(Posts.explore(ctx.user, opts(p, [:limit, :offset])), &S.post(&1, ctx.user))}}
  end

  def get_reels(ctx, p),
    do: {:ok, S.posts_page(Posts.reels_feed(ctx.user, opts(p, [:cursor, :limit])), ctx.user)}

  def search(ctx, %{"q" => q} = p) do
    type = p["type"] || "all"

    users =
      if type in ["all", "users"],
        do:
          q
          |> Accounts.search_users()
          |> Enum.reject(&Social.blocked_between?(ctx.user.id, &1.id))
          |> Enum.map(&S.user_summary/1),
        else: []

    tags = if type in ["all", "hashtags"], do: Posts.search_hashtags(q), else: []
    locations = if type in ["all", "locations"], do: Posts.search_locations(q), else: []
    {:ok, %{users: users, hashtags: tags, locations: locations}}
  end

  def get_hashtag(ctx, %{"name" => name} = p) do
    sort = if p["sort"] == "top", do: :top, else: :recent
    posts = Posts.hashtag_posts(ctx.user, name, [sort: sort] ++ opts(p, [:cursor, :limit]))

    {:ok,
     Map.merge(S.posts_page(posts, ctx.user), %{
       hashtag: String.downcase(String.trim_leading(name, "#")),
       posts_count: Posts.count_hashtag_posts(ctx.user, name)
     })}
  end

  def get_location(ctx, %{"name" => name} = p) do
    {:ok,
     Map.put(
       S.posts_page(Posts.location_posts(ctx.user, name, opts(p, [:cursor, :limit])), ctx.user),
       :location,
       name
     )}
  end

  def get_content_calendar(ctx, p) do
    now = DateTime.utc_now()
    from = parse_time(p["from"], DateTime.add(now, -30, :day))
    to = parse_time(p["to"], DateTime.add(now, 60, :day))
    posts = Posts.list_own_posts(ctx.user, from: from, to: to, limit: 100)

    stories =
      ctx.user
      |> Stories.list_archive(limit: 500)
      |> Enum.filter(
        &(DateTime.compare(&1.display_at, from) != :lt and
            DateTime.compare(&1.display_at, to) != :gt)
      )

    items =
      (Enum.map(posts, &%{type: "post", display_at: &1.display_at, item: S.post(&1, ctx.user)}) ++
         Enum.map(
           stories,
           &%{type: "story", display_at: &1.display_at, item: S.story(&1, ctx.user)}
         ))
      |> Enum.sort_by(& &1.display_at, DateTime)
      |> Enum.map(&%{&1 | display_at: S.iso(&1.display_at)})

    {:ok, %{from: S.iso(from), to: S.iso(to), now: S.iso(now), items: items}}
  end

  ## ── Saved ────────────────────────────────────────────────────────────

  def list_saved(ctx, p) do
    {:ok,
     %{
       data:
         Enum.map(Posts.list_saved(ctx.user, opts(p, [:collection_id])), &S.post(&1, ctx.user))
     }}
  end

  def list_collections(ctx, _),
    do: {:ok, %{data: Enum.map(Posts.list_collections(ctx.user), &S.collection/1)}}

  def create_collection(ctx, p) do
    with {:ok, c} <- Posts.create_collection(ctx.user, p), do: {:created, S.collection(c)}
  end

  def rename_collection(ctx, %{"id" => id} = p) do
    with %{} = c <- Posts.get_collection(ctx.user, id) || {:error, :not_found},
         {:ok, c} <- Posts.rename_collection(ctx.user, c, p) do
      {:ok, S.collection(c)}
    end
  end

  def delete_collection(ctx, %{"id" => id}) do
    with %{} = c <- Posts.get_collection(ctx.user, id) || {:error, :not_found},
         {:ok, _} <- Posts.delete_collection(ctx.user, c) do
      {:ok, %{id: c.id, deleted: true}}
    end
  end

  ## ── Stories ──────────────────────────────────────────────────────────

  def get_story_tray(ctx, _) do
    {:ok,
     %{
       data:
         Enum.map(Stories.tray(ctx.user), fn e ->
           %{
             user: S.user_summary(e.user),
             stories_count: e.count,
             unseen_count: e.unseen,
             latest_at: S.iso(e.latest_at),
             has_close_friends_story: e.close_friends
           }
         end)
     }}
  end

  def create_story(ctx, p) do
    media_id =
      cond do
        p["media_id"] ->
          {:ok, p["media_id"], nil}

        p["url"] || p["data"] || p["file"] ->
          with {:ok, a} <- ingest_inline(ctx.user, p), do: {:ok, a.id, a}

        true ->
          {:error, "provide media_id, url or data"}
      end

    with {:ok, id, inline} <- media_id do
      case Stories.create_story(ctx.user, Map.put(p, "media_id", id)) do
        {:ok, s} ->
          {:created, S.story(s, ctx.user)}

        error ->
          if inline, do: Media.delete_asset(inline)
          error
      end
    end
  end

  def list_story_archive(ctx, p) do
    {:ok,
     %{data: Enum.map(Stories.list_archive(ctx.user, opts(p, [:limit])), &S.story(&1, ctx.user))}}
  end

  def list_user_stories(ctx, %{"username" => n}) do
    visible_user!(ctx, n, fn u ->
      {:ok, %{data: Enum.map(Stories.list_active_stories(ctx.user, u), &S.story(&1, ctx.user))}}
    end)
  end

  def update_story(ctx, %{"id" => id} = p) do
    with {:ok, s} <- Stories.get_own_story(ctx.user, id),
         {:ok, s} <- Stories.update_story(ctx.user, s, Map.delete(p, "id")) do
      {:ok, S.story(s, ctx.user)}
    end
  end

  def delete_story(ctx, %{"id" => id}) do
    with {:ok, s} <- Stories.get_own_story(ctx.user, id),
         {:ok, _} <- Stories.delete_story(ctx.user, s) do
      {:ok, %{id: s.id, deleted: true}}
    end
  end

  def view_story(ctx, %{"id" => id}) do
    story!(ctx, id, fn s ->
      Stories.mark_viewed(ctx.user, s)
      {:ok, %{id: s.id, seen: true}}
    end)
  end

  def get_story_viewers(ctx, %{"id" => id}) do
    with {:ok, s} <- Stories.get_own_story(ctx.user, id) do
      {:ok,
       %{
         data:
           Enum.map(Stories.list_viewers(ctx.user, s), fn v ->
             %{
               user: S.user_summary(v.viewer),
               reaction: v.reaction,
               viewed_at: S.iso(v.inserted_at)
             }
           end)
       }}
    end
  end

  def react_to_story(ctx, %{"id" => id, "emoji" => emoji}) do
    story!(ctx, id, fn s ->
      with {:ok, m} <- Stories.react(ctx.user, s, emoji), do: {:ok, S.message(m)}
    end)
  end

  def reply_to_story(ctx, %{"id" => id, "text" => text}) do
    story!(ctx, id, fn s ->
      with {:ok, m} <- Stories.reply(ctx.user, s, text), do: {:ok, S.message(m)}
    end)
  end

  ## ── Highlights ───────────────────────────────────────────────────────

  def list_highlights(ctx, %{"username" => n}) do
    visible_user!(ctx, n, fn u ->
      {:ok, %{data: Enum.map(Stories.list_highlights(ctx.user, u), &S.highlight(&1, ctx.user))}}
    end)
  end

  def get_highlight(ctx, %{"id" => id}) do
    with {:ok, h} <- Stories.get_visible_highlight(ctx.user, id),
         do: {:ok, S.highlight(h, ctx.user)}
  end

  def create_highlight(ctx, p) do
    with {:ok, h} <- Stories.create_highlight(ctx.user, p),
         do: {:created, S.highlight(h, ctx.user)}
  end

  def update_highlight(ctx, %{"id" => id} = p) do
    with {:ok, h} <- Stories.get_own_highlight(ctx.user, id),
         {:ok, h} <- Stories.update_highlight(ctx.user, h, Map.delete(p, "id")) do
      {:ok, S.highlight(h, ctx.user)}
    end
  end

  def delete_highlight(ctx, %{"id" => id}) do
    with {:ok, h} <- Stories.get_own_highlight(ctx.user, id),
         {:ok, _} <- Stories.delete_highlight(ctx.user, h) do
      {:ok, %{id: h.id, deleted: true}}
    end
  end

  ## ── Messages ─────────────────────────────────────────────────────────

  def list_conversations(ctx, p) do
    {:ok,
     %{
       data:
         Enum.map(
           Messaging.list_conversations(ctx.user, opts(p, [:limit])),
           &S.conversation(&1, ctx.user)
         )
     }}
  end

  def start_conversation(ctx, %{"usernames" => names} = p) do
    users = names |> Accounts.list_users_by_usernames() |> Enum.reject(&(&1.id == ctx.user.id))

    result =
      case users do
        [] -> {:error, "no matching users"}
        [one] -> Messaging.get_or_create_direct(ctx.user, one)
        many -> Messaging.create_group(ctx.user, many, p["title"])
      end

    with {:ok, convo} <- result do
      if is_binary(p["message"]),
        do: Messaging.send_message(ctx.user, convo, %{"body" => p["message"]})

      {:ok, convo} = Messaging.get_conversation(ctx.user, convo.id)
      {:created, S.conversation(convo, ctx.user)}
    end
  end

  def get_messages(ctx, %{"id" => id} = p) do
    convo!(ctx, id, fn c ->
      {:ok,
       %{
         conversation: S.conversation(c, ctx.user),
         data: Enum.map(Messaging.list_messages(c, opts(p, [:before_id, :limit])), &S.message/1)
       }}
    end)
  end

  def send_message(ctx, %{"id" => id} = p) do
    convo!(ctx, id, fn c ->
      with {:ok, m} <- Messaging.send_message(ctx.user, c, Map.delete(p, "id")),
           do: {:created, S.message(m)}
    end)
  end

  def send_direct_message(ctx, %{"username" => n, "body" => body}) do
    user!(n, fn u ->
      with {:ok, c} <- Messaging.get_or_create_direct(ctx.user, u),
           {:ok, m} <- Messaging.send_message(ctx.user, c, %{"body" => body}) do
        {:created, S.message(m)}
      end
    end)
  end

  def mark_conversation_read(ctx, %{"id" => id}) do
    convo!(ctx, id, fn c ->
      Messaging.mark_read(ctx.user, c)
      {:ok, %{id: c.id, unread: false}}
    end)
  end

  def react_to_message(ctx, %{"id" => id} = p) do
    with %{} = m <- Messaging.get_message(id) || {:error, :not_found},
         {:ok, m} <- Messaging.toggle_reaction(ctx.user, m, p["emoji"] || "❤️") do
      {:ok, S.message(m)}
    end
  end

  def unsend_message(ctx, %{"id" => id}) do
    with %{} = m <- Messaging.get_message(id) || {:error, :not_found},
         {:ok, _} <- Messaging.unsend_message(ctx.user, m) do
      {:ok, %{id: m.id, deleted: true}}
    end
  end

  ## ── Activity ─────────────────────────────────────────────────────────

  def list_notifications(ctx, p) do
    {:ok,
     %{
       data:
         Enum.map(
           Notifications.list_notifications(
             ctx.user,
             opts(p, [:unread_only, :limit, :before_id, :after_id])
           ),
           &S.notification/1
         )
     }}
  end

  def mark_notifications_read(ctx, p) do
    with {:ok, n} <- Notifications.mark_all_read(ctx.user, opts(p, [:up_to_id])),
         do: {:ok, %{marked_read: n}}
  end
end
