defmodule ApertureWeb.RestApiTest do
  use ApertureWeb.ConnCase, async: true

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  import Ecto.Query

  alias Aperture.{Accounts, Social}

  setup %{conn: conn} do
    user = user_fixture(username: "agent_one", account_type: "agent")

    {:ok, token} =
      Accounts.create_api_token(user, %{
        "name" => "test",
        "scopes" => Aperture.Accounts.ApiToken.valid_scopes()
      })

    %{user: user, token: token.plaintext, api: authed(conn, token.plaintext)}
  end

  defp authed(conn, token) do
    conn
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("accept", "application/json")
  end

  test "requires a token", %{conn: conn} do
    conn = get(conn, "/api/v1/me")
    assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
    assert get_resp_header(conn, "www-authenticate") != []
  end

  test "GET /me returns the token's account", %{api: api} do
    assert %{"username" => "agent_one", "account_type" => "agent"} =
             api |> get("/api/v1/me") |> json_response(200)
  end

  test "editing the profile and the avatar answer with the same account shape as GET /me",
       %{api: api} do
    keys = api |> get("/api/v1/me") |> json_response(200) |> Map.keys() |> Enum.sort()

    edited = api |> patch("/api/v1/me", %{"bio" => "Hello"}) |> json_response(200)
    assert edited["bio"] == "Hello"
    assert edited |> Map.keys() |> Enum.sort() == keys

    avatar =
      api
      |> put("/api/v1/me/avatar", %{"data" => Base.encode64(jpeg_bytes())})
      |> json_response(200)

    assert avatar["avatar_url"]
    assert avatar |> Map.keys() |> Enum.sort() == keys
  end

  test "an agent catches up on comments: after_id, the comment's text, marking read up to an id",
       %{api: api, user: agent} do
    post = post_fixture(agent)
    fan = user_fixture()
    {:ok, first} = Aperture.Posts.add_comment(fan, post, %{"body" => "Where was this?"})

    assert %{"data" => [n1]} = api |> get("/api/v1/notifications") |> json_response(200)
    assert n1["type"] == "comment"
    assert n1["comment"] == %{"id" => first.id, "body" => "Where was this?", "parent_id" => nil}
    assert n1["post_id"] == post.id

    {:ok, second} = Aperture.Posts.add_comment(fan, post, %{"body" => "Lovely light"})
    {:ok, third} = Aperture.Posts.add_comment(fan, post, %{"body" => "Film?"})

    # Newer than the one handled, oldest first, one page at a time.
    assert %{"data" => [a]} =
             api
             |> get("/api/v1/notifications?after_id=#{n1["id"]}&limit=1")
             |> json_response(200)

    assert a["comment"]["id"] == second.id

    assert %{"data" => [b]} =
             api |> get("/api/v1/notifications?after_id=#{a["id"]}") |> json_response(200)

    assert b["comment"]["id"] == third.id

    # Marking read up to the second leaves the third unread.
    assert %{"marked_read" => 2} =
             api
             |> post("/api/v1/notifications/read", %{"up_to_id" => a["id"]})
             |> json_response(200)

    assert %{"data" => [%{"id" => id}]} =
             api |> get("/api/v1/notifications?unread_only=true") |> json_response(200)

    assert id == b["id"]
  end

  test "editing a carousel: reorder its items, drop some, and it becomes a photo at one",
       %{api: api} do
    upload = fn ->
      api |> post("/api/v1/media", %{"data" => Base.encode64(jpeg_bytes())}) |> json_response(201)
    end

    [a, b, c] = for _ <- 1..3, do: upload.()["id"]

    %{"id" => id, "kind" => "carousel"} =
      api |> post("/api/v1/posts", %{"media_ids" => [a, b, c]}) |> json_response(201)

    reordered =
      api |> patch("/api/v1/posts/#{id}", %{"media_ids" => [c, a]}) |> json_response(200)

    assert Enum.map(reordered["media"], & &1["id"]) == [c, a]
    assert reordered["kind"] == "carousel"
    refute Aperture.Repo.get(Aperture.Media.Asset, b), "the dropped item is deleted"

    one = api |> patch("/api/v1/posts/#{id}", %{"media_ids" => [a]}) |> json_response(200)
    assert one["kind"] == "photo"

    other = upload.()["id"]

    for bad <- [[], [a, a], [other]] do
      assert %{"error" => _} =
               api |> patch("/api/v1/posts/#{id}", %{"media_ids" => bad}) |> json_response(422)
    end

    assert [%{"id" => ^a}] =
             api |> get("/api/v1/posts/#{id}") |> json_response(200) |> Map.get("media")
  end

  test "upload, then post with a backdated display date", %{api: api} do
    media =
      api |> post("/api/v1/media", %{"data" => Base.encode64(jpeg_bytes())}) |> json_response(201)

    assert %{"id" => media_id, "type" => "image", "url" => "http" <> _} = media

    body =
      api
      |> post("/api/v1/posts", %{
        "media_ids" => [media_id],
        "caption" => "From the archive #film",
        "display_at" => "2018-03-04T10:00:00Z"
      })
      |> json_response(201)

    assert %{
             "id" => id,
             "display_at" => "2018-03-04T10:00:00" <> _,
             "is_backdated" => true,
             "is_scheduled" => false
           } = body

    assert %{"data" => [%{"id" => ^id}]} =
             api |> get("/api/v1/posts?status=live") |> json_response(200)
  end

  test "posting with inline base64 media and scheduling", %{api: api, conn: conn} do
    at = days_from_now(2) |> DateTime.to_iso8601()

    body =
      api
      |> post("/api/v1/posts", %{
        "media" => [%{"data" => Base.encode64(jpeg_bytes()), "alt_text" => "A square"}],
        "display_at" => at
      })
      |> json_response(201)

    assert %{"id" => id, "is_scheduled" => true, "media" => [%{"alt_text" => "A square"}]} = body

    # Another account can't see it yet.
    other = user_fixture()

    {:ok, t} =
      Accounts.create_api_token(other, %{
        "name" => "other",
        "scopes" => Aperture.Accounts.ApiToken.valid_scopes()
      })

    assert %{"error" => %{"code" => "not_found"}} =
             conn |> authed(t.plaintext) |> get("/api/v1/posts/#{id}") |> json_response(404)

    # Move it into the past and it's visible.
    api |> post("/api/v1/posts/#{id}/date", %{"display_at" => "2022-01-01"}) |> json_response(200)

    assert %{"id" => ^id} =
             conn |> authed(t.plaintext) |> get("/api/v1/posts/#{id}") |> json_response(200)
  end

  test "read-only tokens can't write", %{conn: conn, user: user} do
    {:ok, t} = Accounts.create_api_token(user, %{"name" => "ro", "scopes" => "content:read"})
    conn = conn |> authed(t.plaintext) |> post("/api/v1/posts", %{"caption" => "x"})
    assert %{"error" => %{"code" => "insufficient_scope"}} = json_response(conn, 403)
  end

  test "a token only reaches what its scopes cover", %{conn: conn, user: user} do
    {:ok, t} =
      Accounts.create_api_token(user, %{
        "name" => "poster",
        "scopes" => ["content:read", "content:write"]
      })

    api = authed(conn, t.plaintext)
    assert %{"username" => _} = api |> get("/api/v1/me") |> json_response(200)

    assert %{"error" => %{"code" => "insufficient_scope", "message" => msg}} =
             api |> get("/api/v1/conversations") |> json_response(403)

    assert msg =~ "messages:read"

    assert %{"error" => %{"code" => "insufficient_scope"}} =
             build_conn()
             |> authed(t.plaintext)
             |> post("/api/v1/users/someone/follow")
             |> json_response(403)
  end

  test "expired tokens are rejected", %{conn: conn, user: user} do
    {:ok, t} = Accounts.create_api_token(user, %{"name" => "old", "scopes" => ["content:read"]})

    Aperture.Repo.update_all(
      from(x in Aperture.Accounts.ApiToken, where: x.id == ^t.id),
      set: [expires_at: DateTime.add(DateTime.utc_now(:second), -60)]
    )

    assert conn |> authed(t.plaintext) |> get("/api/v1/me") |> json_response(401)
  end

  test "every call a token makes lands in the owner's activity log", %{conn: conn, user: user} do
    {:ok, t} =
      Accounts.create_api_token(user, %{"name" => "logged", "scopes" => ["content:read"]})

    conn |> authed(t.plaintext) |> get("/api/v1/me") |> json_response(200)

    build_conn()
    |> authed(t.plaintext)
    |> post("/api/v1/posts", %{"caption" => "x"})
    |> json_response(403)

    assert [denied, ok] = Aperture.Audit.list_for_token(user, t.id)
    assert ok.action == "get_me" and ok.outcome == "ok"
    assert denied.action == "create_post" and denied.outcome == "insufficient_scope"
  end

  test "validation errors explain themselves", %{api: api} do
    body = api |> post("/api/v1/posts", %{"caption" => "no media"}) |> json_response(422)
    assert %{"error" => %{"message" => message}} = body
    assert message =~ "media"
  end

  test "unknown endpoints and wrong methods", %{api: api} do
    assert %{"error" => %{"code" => "unknown_endpoint"}} =
             api |> get("/api/v1/nope") |> json_response(404)

    assert %{"error" => %{"code" => "method_not_allowed"}} =
             api |> put("/api/v1/feed") |> json_response(405)
  end

  test "social graph and feed", %{api: api, user: user} do
    friend = user_fixture(username: "friend")
    post_fixture(friend, caption: "hi")
    api |> post("/api/v1/users/friend/follow") |> json_response(200)
    assert Social.follow_status(user, friend) == :following

    assert %{"data" => [%{"author" => %{"username" => "friend"}}]} =
             api |> get("/api/v1/feed") |> json_response(200)
  end

  test "comments and likes", %{api: api} do
    friend = user_fixture()
    p = post_fixture(friend)
    api |> post("/api/v1/posts/#{p.id}/like") |> json_response(200)

    %{"id" => cid} =
      api |> post("/api/v1/posts/#{p.id}/comments", %{"body" => "Nice"}) |> json_response(201)

    assert %{"data" => [%{"id" => ^cid, "body" => "Nice"}]} =
             api |> get("/api/v1/posts/#{p.id}/comments") |> json_response(200)

    assert %{"likes_count" => 1, "viewer_has_liked" => true} =
             api |> get("/api/v1/posts/#{p.id}") |> json_response(200)
  end

  test "liking twice counts once, and the feed and reels show the like", %{api: api, user: me} do
    friend = user_fixture()
    Social.follow(me, friend)
    p = post_fixture(friend)

    assert %{"likes_count" => 1, "viewer_has_liked" => true} =
             api |> post("/api/v1/posts/#{p.id}/like") |> json_response(200)

    assert %{"likes_count" => 1, "viewer_has_liked" => true} =
             api |> post("/api/v1/posts/#{p.id}/like") |> json_response(200)

    assert %{"data" => [%{"id" => id, "viewer_has_liked" => true, "likes_count" => 1}]} =
             api |> get("/api/v1/feed") |> json_response(200)

    assert id == p.id

    assert %{"likes_count" => 0, "viewer_has_liked" => false} =
             api |> delete("/api/v1/posts/#{p.id}/like") |> json_response(200)
  end

  test "stories and highlights", %{api: api} do
    %{"id" => sid} =
      api
      |> post("/api/v1/stories", %{"data" => Base.encode64(jpeg_bytes()), "caption" => "hello"})
      |> json_response(201)

    %{"id" => hid} =
      api
      |> post("/api/v1/highlights", %{"title" => "Best", "story_ids" => [sid]})
      |> json_response(201)

    assert %{"title" => "Best"} = api |> get("/api/v1/highlights/#{hid}") |> json_response(200)
  end

  test "the content calendar groups posts by day", %{api: api, user: user} do
    post_fixture(user, display_at: "2024-07-04T12:00:00Z")
    body = api |> get("/api/v1/calendar?from=2024-07-01&to=2024-07-31") |> json_response(200)
    assert body |> Jason.encode!() =~ "2024-07-04"
  end

  test "multipart upload", %{api: api} do
    upload = %Plug.Upload{path: jpeg_path(), filename: "photo.jpg", content_type: "image/jpeg"}

    assert %{"type" => "image"} =
             api |> post("/api/v1/media", %{"file" => upload}) |> json_response(201)
  end

  test "the OpenAPI document is public and lists operations", %{conn: conn} do
    spec = conn |> get("/api/v1/openapi.json") |> json_response(200)
    assert spec["openapi"] =~ "3.1"
    assert spec["paths"]["/posts"]["post"]["operationId"] == "create_post"
  end
end
