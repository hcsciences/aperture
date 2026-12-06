defmodule Aperture.ModerationTest do
  use ApertureWeb.ConnCase, async: true

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.{Accounts, Devices, Messaging, Moderation, Notifications, Posts, Repo}
  alias Aperture.Moderation.Report

  @verifier "a-very-long-pkce-verifier-string-with-enough-entropy-1234567890"

  # A signed-in app's access token, as the iPhone app holds after sign-in.
  defp app_token(user) do
    challenge = :crypto.hash(:sha256, @verifier) |> Base.url_encode64(padding: false)

    code =
      Devices.create_code(user, %{
        "code_challenge" => challenge,
        "redirect_uri" => "aperture://oauth",
        "device_name" => "iPhone"
      })

    {:ok, %{access_token: token, grant: grant}} =
      Devices.exchange_code(code, @verifier, "aperture://oauth")

    {token, grant}
  end

  defp api(token) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("accept", "application/json")
  end

  setup do
    admin = user_fixture(username: "admin1", role: "admin")
    author = user_fixture(username: "author1")
    reporter = user_fixture(username: "reporter1")
    post = post_fixture(author, %{caption: "Something rude"})
    %{admin: admin, author: author, reporter: reporter, post: post}
  end

  describe "reporting" do
    test "files a report, keeps the caption, and tells every admin", ctx do
      assert {:ok, %Report{} = r} =
               Moderation.report(ctx.reporter, %{
                 "subject_type" => "post",
                 "subject_id" => ctx.post.id,
                 "reason" => "harassment",
                 "details" => " mean "
               })

      assert r.subject_user_id == ctx.author.id
      assert r.excerpt == "Something rude"
      assert r.details == "mean"

      assert [n] = Notifications.list_notifications(ctx.admin)
      assert n.type == "report"
      assert Notifications.list_notifications(ctx.author) == []
    end

    test "reporting again updates the open report", ctx do
      attrs = %{"subject_type" => "post", "subject_id" => ctx.post.id, "reason" => "spam"}
      {:ok, _} = Moderation.report(ctx.reporter, attrs)
      {:ok, _} = Moderation.report(ctx.reporter, %{attrs | "reason" => "scam"})
      assert [%Report{reason: "scam"}] = Repo.all(Report)
    end

    test "can't report what you can't see, or your own things", ctx do
      private = user_fixture(username: "private1", is_private: true)
      Accounts.update_user_profile(private, %{"is_private" => true})
      hidden = post_fixture(Repo.reload(private))

      assert {:error, :not_found} =
               Moderation.report(ctx.reporter, %{
                 "subject_type" => "post",
                 "subject_id" => hidden.id,
                 "reason" => "spam"
               })

      assert {:error, "You can't report your own post."} =
               Moderation.report(ctx.author, %{
                 "subject_type" => "post",
                 "subject_id" => ctx.post.id,
                 "reason" => "spam"
               })
    end

    test "a message only by someone in the conversation", ctx do
      {:ok, convo} = Messaging.get_or_create_direct(ctx.author, ctx.reporter)
      {:ok, msg} = Messaging.send_message(ctx.author, convo, %{"body" => "go away"})
      outsider = user_fixture()
      attrs = %{"subject_type" => "message", "subject_id" => msg.id, "reason" => "harassment"}

      assert {:error, :not_found} = Moderation.report(outsider, attrs)
      assert {:ok, %Report{excerpt: "go away"}} = Moderation.report(ctx.reporter, attrs)
    end

    test "over the API", ctx do
      {token, _} = app_token(ctx.reporter)

      assert %{"status" => "open"} =
               api(token)
               |> post("/api/v1/reports", %{
                 subject_type: "user",
                 subject_id: ctx.author.id,
                 reason: "spam"
               })
               |> json_response(201)

      assert %{"error" => %{"code" => "invalid_params"}} =
               api(token)
               |> post("/api/v1/reports", %{subject_type: "user", subject_id: 1, reason: "meh"})
               |> json_response(400)
    end
  end

  describe "resolving" do
    setup ctx do
      {:ok, _} =
        Moderation.report(ctx.reporter, %{
          "subject_type" => "post",
          "subject_id" => ctx.post.id,
          "reason" => "nudity"
        })

      :ok
    end

    test "the queue is for admins, one entry per reported thing", ctx do
      other = user_fixture()

      {:ok, _} =
        Moderation.report(other, %{
          "subject_type" => "post",
          "subject_id" => ctx.post.id,
          "reason" => "spam"
        })

      assert Moderation.list_open(ctx.reporter) == []
      assert [%{subject_type: "post", reports: [_, _]}] = Moderation.list_open(ctx.admin)
      assert Moderation.open_count() == 1
    end

    test "dismiss closes it and leaves the post", ctx do
      assert {:error, :forbidden} =
               Moderation.resolve(ctx.reporter, "post", ctx.post.id, "dismiss")

      assert :ok = Moderation.resolve(ctx.admin, "post", ctx.post.id, "dismiss")
      assert Moderation.list_open(ctx.admin) == []
      assert Posts.get_post(ctx.post.id)
    end

    test "remove deletes the post", ctx do
      assert :ok = Moderation.resolve(ctx.admin, "post", ctx.post.id, "remove")
      refute Posts.get_post(ctx.post.id)
      assert [%Report{resolution: "removed"}] = Repo.all(Report)
    end

    test "an admin can open the reported media while it waits", ctx do
      [asset] = Repo.preload(ctx.post, :media).media
      private_admin = Repo.reload(ctx.admin)
      assert Moderation.admin_may_view_asset?(private_admin, asset)
      refute Moderation.admin_may_view_asset?(ctx.reporter, asset)
      :ok = Moderation.resolve(ctx.admin, "post", ctx.post.id, "dismiss")
      refute Moderation.admin_may_view_asset?(private_admin, asset)
    end

    test "suspend locks the account out and hides it", ctx do
      {token, _} = app_token(ctx.author)
      Aperture.Social.follow(ctx.reporter, ctx.author)
      story_fixture(ctx.author)
      assert Enum.any?(Posts.feed(ctx.reporter), &(&1.user_id == ctx.author.id))
      assert [_] = Aperture.Stories.tray(ctx.reporter)
      assert :ok = Moderation.resolve(ctx.admin, "post", ctx.post.id, "suspend")

      author = Repo.reload(ctx.author)
      assert author.suspended_at
      assert Repo.all(Report) |> Enum.all?(&(&1.resolution == "suspended"))

      # Signed out everywhere, and the password no longer works.
      assert %{"error" => _} = api(token) |> get("/api/v1/me") |> json_response(401)

      refute Accounts.get_user_by_login_and_password("author1", valid_user_password())

      # Gone for everyone else, followers included.
      refute Accounts.get_user_by_username("author1")
      refute Enum.any?(Posts.feed(ctx.reporter), &(&1.user_id == author.id))
      assert Aperture.Stories.tray(ctx.reporter) == []
      assert {:error, :not_found} = Posts.get_visible_post(ctx.reporter, ctx.post.id)
      assert Accounts.search_users("author1") == []

      # And back again.
      {:ok, _} = Accounts.unsuspend_user(ctx.admin, author)
      assert Accounts.get_user_by_username("author1")
    end

    test "admins can't be suspended", ctx do
      other_admin = user_fixture(role: "admin")
      assert {:error, :forbidden} = Accounts.suspend_user(ctx.admin, other_admin)
    end
  end

  describe "blocking" do
    test "the blocker still sees the profile, to unblock; the blocked sees nothing", ctx do
      {:ok, _} = Aperture.Social.block(ctx.reporter, ctx.author)
      {mine, _} = app_token(ctx.reporter)
      {theirs, _} = app_token(ctx.author)

      assert %{"relationship" => %{"blocking" => true}, "can_view_content" => false} =
               api(mine) |> get("/api/v1/users/author1") |> json_response(200)

      assert api(theirs) |> get("/api/v1/users/reporter1") |> json_response(404)
    end
  end

  describe "deleting an account from the app" do
    test "needs the username and a recent sign-in", ctx do
      {token, grant} = app_token(ctx.reporter)

      assert %{"error" => %{"code" => "unprocessable"}} =
               api(token) |> delete("/api/v1/me", %{confirm: "nope"}) |> json_response(422)

      # An old sign-in has to sign in again first.
      grant
      |> Ecto.Changeset.change(inserted_at: DateTime.add(DateTime.utc_now(:second), -3600))
      |> Repo.update!()

      assert %{"error" => %{"code" => "recent_sign_in_required"}} =
               api(token) |> delete("/api/v1/me", %{confirm: "reporter1"}) |> json_response(403)

      {fresh, _} = app_token(ctx.reporter)

      assert %{"deleted" => true} =
               api(fresh) |> delete("/api/v1/me", %{confirm: "Reporter1 "}) |> json_response(200)

      refute Repo.reload(ctx.reporter)
    end

    test "an agent token can't", ctx do
      {:ok, t} =
        Accounts.create_api_token(ctx.reporter, %{
          "name" => "agent",
          "scopes" => Aperture.Accounts.ApiToken.valid_scopes()
        })

      assert %{"error" => _} =
               api(t.plaintext)
               |> delete("/api/v1/me", %{confirm: "reporter1"})
               |> json_response(422)

      assert Repo.reload(ctx.reporter)
    end
  end
end
