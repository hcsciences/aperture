defmodule ApertureWeb.ModerationLiveTest do
  use ApertureWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.{Moderation, Posts, Repo, Social}

  setup :register_and_log_in_user

  setup %{user: user} do
    author = user_fixture(username: "loudmouth")
    post = post_fixture(author, caption: "Rude words")
    Social.follow(user, author)
    %{author: author, post: post}
  end

  test "report a post from the web, then block", %{conn: conn, post: post, user: user} do
    {:ok, view, _} = live(conn, ~p"/p/#{post.id}")
    assert has_element?(view, "#report-post-#{post.id}")

    {:ok, view, _} = live(conn, ~p"/report/post/#{post.id}?return_to=/p/#{post.id}")

    view
    |> form("#report-form", report: %{reason: "harassment", details: "Not nice"})
    |> render_submit()

    assert has_element?(view, "#report-sent")
    assert [%{reason: "harassment", reporter_id: uid}] = Repo.all(Moderation.Report)
    assert uid == user.id

    view |> element("#block-after-report") |> render_click()
    assert Social.blocking?(user, Repo.reload(post.user))
  end

  test "the return link stays on this site", %{conn: conn, post: post} do
    {:ok, _view, html} = live(conn, ~p"/report/post/#{post.id}?return_to=//evil.example")
    refute html =~ "evil.example"
  end

  test "admins review reports and remove the post", %{post: post, user: user} do
    {:ok, _} =
      Moderation.report(user, %{
        "subject_type" => "post",
        "subject_id" => post.id,
        "reason" => "spam"
      })

    admin = user_fixture(role: "admin")
    conn = log_in_user(build_conn(), admin)

    {:ok, view, _} = live(conn, ~p"/admin/reports")
    assert has_element?(view, "#report-post-#{post.id}", "Spam")

    view |> element("#remove-post-#{post.id}") |> render_click()
    refute has_element?(view, "#report-post-#{post.id}")
    refute Posts.get_post(post.id)
  end

  test "admins suspend from Members, and lift it", %{author: author} do
    admin = user_fixture(role: "admin")
    conn = log_in_user(build_conn(), admin)
    {:ok, view, _} = live(conn, ~p"/admin")

    view |> element("#suspend-#{author.id}") |> render_click()
    assert Repo.reload(author).suspended_at
    assert has_element?(view, "#unsuspend-#{author.id}")

    view |> element("#unsuspend-#{author.id}") |> render_click()
    refute Repo.reload(author).suspended_at
  end

  test "members can't open the queue", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/reports")
  end
end
