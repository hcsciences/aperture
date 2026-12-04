defmodule ApertureWeb.UserSessionControllerTest do
  use ApertureWeb.ConnCase, async: true

  import Aperture.AccountsFixtures

  setup do
    %{user: user_fixture(username: "maya", email: "maya@example.com")}
  end

  describe "POST /users/log-in" do
    test "logs in with a username", %{conn: conn, user: user} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"login" => "maya", "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"

      conn = get(recycle(conn), ~p"/")
      assert html_response(conn, 200) =~ user.username
    end

    test "logs in with an email and remembers the session", %{conn: conn} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "login" => "maya@example.com",
            "password" => valid_user_password(),
            "remember_me" => "true"
          }
        })

      assert conn.resp_cookies["_aperture_web_user_remember_me"]
      assert redirected_to(conn) == ~p"/"
    end

    test "rejects a bad password without revealing which part was wrong", %{conn: conn} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"login" => "maya", "password" => "wrong password"}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "That username or password isn't right."

      assert redirected_to(conn) == ~p"/accounts/login"
      refute get_session(conn, :user_token)
    end
  end

  describe "DELETE /users/log-out" do
    test "logs the user out", %{conn: conn, user: user} do
      conn = conn |> log_in_user(user) |> delete(~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
    end
  end
end
