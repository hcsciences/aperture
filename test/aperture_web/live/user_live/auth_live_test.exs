defmodule ApertureWeb.UserLive.AuthLiveTest do
  use ApertureWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Aperture.AccountsFixtures

  describe "signup" do
    test "renders and validates", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup")
      assert has_element?(lv, "#registration_form")

      html =
        lv
        |> form("#registration_form", user: %{"username" => "a b", "email" => "nope"})
        |> render_change()

      assert html =~ "may only contain letters"
    end

    test "creates an account and submits the login form", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup")

      form =
        form(lv, "#registration_form",
          user: %{
            "username" => "newbie",
            "name" => "New Person",
            "email" => "newbie@example.com",
            "password" => valid_user_password()
          }
        )

      render_submit(form)
      conn = follow_trigger_action(form, conn)
      assert redirected_to(conn) == ~p"/"
      assert Aperture.Accounts.get_user_by_username("newbie")
    end

    test "redirects people who are already logged in", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/accounts/signup")
    end
  end

  describe "login" do
    test "renders the form", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/login")
      assert has_element?(lv, "#login_form")
    end
  end

  describe "security settings" do
    setup :register_and_log_in_user

    test "renders the email and password forms", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/security")
      assert has_element?(lv, "#email_form")
      assert has_element?(lv, "#password_form")
    end

    test "requires login", %{conn: _} do
      conn = build_conn()
      assert {:error, {:redirect, %{to: "/accounts/login"}}} = live(conn, ~p"/accounts/security")
    end
  end
end
