defmodule ApertureWeb.PagesTest do
  use ApertureWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.{Messaging, Posts, Social, Stories}

  setup :register_and_log_in_user

  setup %{user: user} do
    friend = user_fixture(username: "friend")
    Social.follow(user, friend)
    Social.follow(friend, user)
    post = post_fixture(friend, caption: "Harbor at dusk #film", location: "Lagos")
    mine = post_fixture(user, caption: "Mine")
    scheduled = post_fixture(user, caption: "Later", display_at: days_from_now(3))
    story = story_fixture(friend, caption: "Today")
    {:ok, convo} = Messaging.get_or_create_direct(user, friend)
    Messaging.send_message(friend, convo, %{"body" => "Hey there"})
    {:ok, h} = Stories.create_highlight(friend, %{"title" => "Trips", "story_ids" => [story.id]})

    %{
      friend: friend,
      post: post,
      mine: mine,
      scheduled: scheduled,
      story: story,
      convo: convo,
      highlight: h
    }
  end

  test "every page renders for a logged-in user", ctx do
    paths = [
      ~p"/",
      ~p"/explore",
      ~p"/explore/search?q=fri",
      ~p"/explore/tags/film",
      ~p"/explore/locations/Lagos",
      ~p"/reels",
      ~p"/p/#{ctx.post.id}",
      ~p"/p/#{ctx.mine.id}/edit",
      ~p"/friend",
      ~p"/friend/tagged",
      ~p"/friend/followers",
      ~p"/#{ctx.user.username}",
      ~p"/stories/friend",
      ~p"/stories/highlights/#{ctx.highlight.id}",
      ~p"/create",
      ~p"/create?type=story",
      ~p"/direct/inbox",
      ~p"/direct/new",
      ~p"/direct/t/#{ctx.convo.id}",
      ~p"/notifications",
      ~p"/saved",
      ~p"/studio",
      ~p"/studio/calendar",
      ~p"/studio/drafts",
      ~p"/studio/archive",
      ~p"/studio/stories",
      ~p"/accounts/edit",
      ~p"/accounts/privacy",
      ~p"/accounts/close-friends",
      ~p"/accounts/blocked",
      ~p"/accounts/api-tokens",
      ~p"/accounts/security"
    ]

    for path <- paths do
      assert {:ok, _lv, html} = live(ctx.conn, path), "#{path} failed to render"

      assert html =~ "<main" or String.starts_with?(path, "/stories"),
             "#{path} rendered without a layout"
    end
  end

  test "the feed shows followed posts and my scheduled queue", %{
    conn: conn,
    post: post,
    scheduled: scheduled
  } do
    {:ok, lv, _} = live(conn, ~p"/")
    assert has_element?(lv, "#posts-#{post.id}")
    refute has_element?(lv, "#posts-#{scheduled.id}")
  end

  test "liking and commenting on a post", %{conn: conn, post: post} do
    {:ok, lv, _} = live(conn, ~p"/p/#{post.id}")
    lv |> element("#post-#{post.id} button[phx-click='post:like']") |> render_click()
    assert Posts.get_post!(post.id).likes_count == 1

    lv |> form("#comment-form", comment: %{body: "Beautiful"}) |> render_submit()
    assert render(lv) =~ "Beautiful"
  end

  test "a scheduled post is hidden from others but shows its banner to me", %{
    conn: conn,
    scheduled: scheduled,
    friend: friend
  } do
    {:ok, _lv, html} = live(conn, ~p"/p/#{scheduled.id}")
    assert html =~ "Only you can see it until then"

    other = build_conn() |> log_in_user(friend)
    {:ok, _lv, html} = live(other, ~p"/p/#{scheduled.id}")
    assert html =~ "isn&#39;t available"
  end

  test "creating a backdated post from an upload", %{conn: conn, user: user} do
    {:ok, lv, _} = live(conn, ~p"/create")

    media =
      file_input(lv, "#create-form", :media, [
        %{name: "photo.jpg", content: jpeg_bytes(), type: "image/jpeg"}
      ])

    render_upload(media, "photo.jpg")

    lv |> form("#create-form", post: %{caption: "Old times", when: "pick"}) |> render_change()

    lv
    |> form("#create-form",
      post: %{
        caption: "Old times",
        when: "pick",
        display_at: "2015-06-01T10:00",
        timezone_offset_minutes: "0"
      }
    )
    |> render_submit(%{"intent" => "publish"})

    assert [post] =
             Posts.list_own_posts(user, status: "live")
             |> Enum.filter(&(&1.caption == "Old times"))

    assert DateTime.compare(post.display_at, ~U[2015-06-01 10:00:00Z]) == :eq
  end

  test "editing a post's date reschedules it", %{conn: conn, mine: mine} do
    {:ok, lv, _} = live(conn, ~p"/p/#{mine.id}/edit")

    lv
    |> form("#edit-form", post: %{display_at: "2030-01-01T09:30", timezone_offset_minutes: "0"})
    |> render_submit(%{"post" => %{"display_touched" => "true"}})

    assert Posts.get_post!(mine.id).display_at |> DateTime.compare(~U[2030-01-01 09:30:00Z]) ==
             :eq
  end

  test "editing a carousel: remove an item and reorder the rest", %{conn: conn, user: user} do
    carousel = post_fixture(user, media_count: 3)
    [a, b, c] = Enum.map(carousel.media, & &1.id)
    {:ok, lv, _} = live(conn, ~p"/p/#{carousel.id}/edit")

    lv |> element("#remove-media-#{b}") |> render_click()
    refute has_element?(lv, "#edit-media-#{b}")
    lv |> element("#edit-media-#{c} button[aria-label='Move earlier']") |> render_click()
    lv |> form("#edit-form") |> render_submit()

    assert Enum.map(Posts.get_post!(carousel.id).media, & &1.id) == [c, a]
  end

  test "studio lists scheduled posts and can publish now", %{conn: conn, scheduled: scheduled} do
    {:ok, lv, _} = live(conn, ~p"/studio")
    assert has_element?(lv, "#studio-post-#{scheduled.id}")
    lv |> element("#studio-post-#{scheduled.id} button", "Publish now") |> render_click()
    refute Posts.get_post!(scheduled.id) |> Aperture.Posts.Post.scheduled?()
  end

  test "sending a direct message", %{conn: conn, convo: convo} do
    {:ok, lv, _} = live(conn, ~p"/direct/t/#{convo.id}")
    assert render(lv) =~ "Hey there"
    lv |> form("#message-form", message: %{body: "Hello back"}) |> render_submit()
    assert render(lv) =~ "Hello back"
  end

  test "creating and revoking an API token", %{conn: conn, user: user} do
    {:ok, lv, _} = live(conn, ~p"/accounts/api-tokens")

    lv
    |> form("#token-form",
      token: %{name: "My agent", scopes: ["content:read", "content:write"], expires_in_days: "30"}
    )
    |> render_submit()

    assert has_element?(lv, "#new-token")
    assert render(lv) =~ "claude mcp add"
    [token] = Aperture.Accounts.list_api_tokens(user)
    assert token.scopes == "content:read,content:write"
    lv |> element("#token-activity-btn-#{token.id}") |> render_click()
    assert has_element?(lv, "#token-activity-#{token.id}")
    lv |> element("#token-#{token.id} button", "Revoke") |> render_click()
    assert Aperture.Accounts.list_api_tokens(user) == []
  end

  test "updating the profile", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/accounts/edit")
    lv |> form("#profile-form", user: %{name: "New Name", bio: "Hello"}) |> render_submit()
    assert render(lv) =~ "Saved."
  end

  test "following from a profile", %{conn: conn, user: user} do
    stranger = user_fixture(username: "stranger")
    {:ok, lv, _} = live(conn, ~p"/stranger")
    lv |> element("button[phx-click='follow']") |> render_click()
    assert Social.follow_status(user, stranger) == :following
  end
end
