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

    defp signup_form(lv, extra \\ %{}) do
      form(
        lv,
        "#registration_form",
        Map.merge(
          %{
            user: %{
              "username" => "newbie",
              "name" => "New Person",
              "email" => "newbie@example.com",
              "password" => valid_user_password()
            }
          },
          extra
        )
      )
    end

    test "the first account needs the setup code and becomes the admin", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup")
      assert has_element?(lv, "#setup_code")

      lv |> signup_form(%{setup_code: "WRONG-CODE"}) |> render_submit()
      refute Aperture.Accounts.get_user_by_username("newbie")
      assert render(lv) =~ "setup code isn"

      form = signup_form(lv, %{setup_code: Aperture.Server.setup_code()})
      render_submit(form)
      conn = follow_trigger_action(form, conn)
      assert redirected_to(conn) == ~p"/"
      assert %{role: "admin"} = Aperture.Accounts.get_user_by_username("newbie")
    end

    test "after setup, signing up needs an invite by default", %{conn: conn} do
      admin = user_fixture(role: "admin")
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup")
      refute has_element?(lv, "#registration_form")
      assert render(lv) =~ "Invite only"

      {:ok, invite} = Aperture.Accounts.create_invite(admin, %{"note" => "for newbie"})
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup?invite=#{invite.plaintext}")
      form = signup_form(lv)
      render_submit(form)
      conn = follow_trigger_action(form, conn)
      assert redirected_to(conn) == ~p"/"
      assert %{role: "member"} = Aperture.Accounts.get_user_by_username("newbie")

      # The link works once.
      {:ok, lv, _html} = live(build_conn(), ~p"/accounts/signup?invite=#{invite.plaintext}")
      assert render(lv) =~ "Invite only"
    end

    test "open and closed sign-up modes", %{conn: conn} do
      user_fixture()
      {:ok, _} = Aperture.Server.update_settings(%{signup_mode: "open"})
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup")
      assert has_element?(lv, "#registration_form")

      {:ok, _} = Aperture.Server.update_settings(%{signup_mode: "closed"})
      {:ok, lv, _html} = live(conn, ~p"/accounts/signup")
      refute has_element?(lv, "#registration_form")

      admin = user_fixture(role: "admin")
      {:ok, invite} = Aperture.Accounts.create_invite(admin)

      assert {:error, :signup_closed} =
               Aperture.Accounts.sign_up(%{}, invite: invite.plaintext)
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
