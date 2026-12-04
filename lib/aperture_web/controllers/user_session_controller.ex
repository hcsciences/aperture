defmodule ApertureWeb.UserSessionController do
  use ApertureWeb, :controller

  alias Aperture.Accounts
  alias ApertureWeb.UserAuth

  def create(conn, %{"_action" => "registered"} = params) do
    create(conn, params, "Welcome to Aperture!")
  end

  def create(conn, params) do
    create(conn, params, "Welcome back!")
  end

  # username-or-email + password login
  defp create(conn, %{"user" => user_params}, info) do
    login = user_params["login"] || user_params["username"] || user_params["email"] || ""
    password = user_params["password"] || ""

    if user = Accounts.get_user_by_login_and_password(login, password) do
      conn
      |> put_flash(:info, info)
      |> UserAuth.log_in_user(user, user_params)
    else
      # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
      conn
      |> put_flash(:error, "That username or password isn't right.")
      |> put_flash(:login, String.slice(login, 0, 160))
      |> redirect(to: ~p"/accounts/login")
    end
  end

  def update_password(conn, %{"user" => user_params} = params) do
    user = conn.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)
    {:ok, {_user, expired_tokens}} = Accounts.update_user_password(user, user_params)

    # disconnect all existing LiveViews with old sessions
    UserAuth.disconnect_sessions(expired_tokens)

    conn
    |> put_session(:user_return_to, ~p"/accounts/security")
    |> put_flash(:info, "Password updated.")
    |> UserAuth.log_in_user(user, params["user"] || %{})
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, "Logged out successfully.")
    |> UserAuth.log_out_user()
  end
end
