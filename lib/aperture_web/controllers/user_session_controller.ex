defmodule ApertureWeb.UserSessionController do
  use ApertureWeb, :controller

  alias Aperture.{Accounts, Audit, RateLimit}
  alias Aperture.Accounts.User
  alias ApertureWeb.UserAuth

  # Password guessing is slowed three ways, each counted before the password
  # is checked so parallel requests can't slip past:
  #
  #   * per account and address: 10 tries in 15 minutes
  #   * per address: 50 tries in 15 minutes, across all accounts
  #   * per account from anywhere: 50 tries in 15 minutes
  #
  # The last one stops guessing spread over many addresses. It could also be
  # used to keep someone out, so it doesn't apply to accounts with two-step
  # sign-in: for those a password alone isn't enough to get in anyway.
  #
  # Behind a trusted proxy (Tailscale Serve) the address comes from
  # X-Forwarded-For; see ApertureWeb.Plugs.RemoteIp. IPv6 is grouped by /64.
  @window :timer.minutes(15)
  @per_account_and_ip 10
  @per_ip 50
  @per_account 50

  # How long someone has to finish the second step after their password.
  @pending_max_age 600

  def create(conn, %{"_action" => "registered"} = params) do
    create(conn, params, "Welcome to Aperture!")
  end

  def create(conn, params) do
    create(conn, params, "Welcome back!")
  end

  defp create(conn, %{"user" => user_params}, info) do
    login = user_params["login"] || user_params["username"] || user_params["email"] || ""
    password = user_params["password"] || ""
    user = Accounts.get_user_by_login(login)

    # Email and username count as one account; unknown names count by name.
    account =
      if user,
        do: {:user, user.id},
        else: {:name, login |> String.trim() |> String.trim_leading("@") |> String.downcase()}

    client = RateLimit.client_key(conn.remote_ip)
    pair_key = {:login, account, client}
    account_key = {:login, account}

    by_pair = RateLimit.count(pair_key, @window)
    by_ip = RateLimit.count({:login, :ip, client}, @window)
    by_account = RateLimit.count(account_key, @window)

    account_ok = by_account <= @per_account or (user && User.two_factor?(user))

    if by_pair <= @per_account_and_ip and by_ip <= @per_ip and account_ok do
      case Accounts.get_user_by_login_and_password(login, password) do
        %User{} = user ->
          RateLimit.reset(pair_key)
          finish_password_step(conn, user, user_params, info)

        nil ->
          # One row per failed try, up to the limit, so a flood can't fill the
          # database.
          if user && by_account <= @per_account,
            do: Audit.security(user, "sign_in_failed", Audit.conn_info(conn))

          # Don't disclose whether the account exists.
          conn
          |> put_flash(:error, "That username or password isn't right.")
          |> put_flash(:login, String.slice(login, 0, 160))
          |> redirect(to: ~p"/accounts/login")
      end
    else
      # Logged once, when a limit is first reached.
      if user && (by_pair == @per_account_and_ip + 1 or by_account == @per_account + 1),
        do: Audit.security(user, "sign_in_blocked", Audit.conn_info(conn))

      conn
      |> put_flash(:error, "Too many sign-in attempts. Wait 15 minutes and try again.")
      |> put_flash(:login, String.slice(login, 0, 160))
      |> redirect(to: ~p"/accounts/login")
    end
  end

  # Re-entering a password to confirm a sensitive change ("sudo mode") doesn't
  # repeat the second step: this session already passed it.
  defp finish_password_step(conn, user, user_params, info) do
    reauth? = match?(%{user: %User{id: id}} when id == user.id, conn.assigns.current_scope)

    if User.two_factor?(user) and not reauth? do
      conn
      |> configure_session(renew: true)
      |> put_session(:pending_2fa, %{
        "user_id" => user.id,
        "at" => System.system_time(:second),
        "remember_me" => user_params["remember_me"] == "true",
        "info" => info
      })
      |> redirect(to: ~p"/accounts/login/verify")
    else
      Audit.security(
        user,
        if(reauth?, do: "password_confirmed", else: "signed_in"),
        Audit.conn_info(conn)
      )

      conn
      |> put_flash(:info, info)
      |> UserAuth.log_in_user(user, user_params)
    end
  end

  @doc """
  Completes a two-factor sign-in. The verification page checks the code or
  passkey, then posts a short-lived signed proof here; it must match the
  account waiting in this browser's session.
  """
  def verify(conn, %{"proof" => proof}) do
    pending = get_session(conn, :pending_2fa)

    with %{"user_id" => uid, "at" => at} <- pending,
         true <- System.system_time(:second) - at <= @pending_max_age,
         {:ok, %{"user_id" => ^uid, "method" => method}} <-
           Phoenix.Token.verify(ApertureWeb.Endpoint, "2fa proof", proof, max_age: 120),
         %User{} = user <- Accounts.get_user(uid) do
      Audit.security(
        user,
        "signed_in",
        Audit.conn_info(conn) ++ [metadata: %{second_factor: method}]
      )

      conn
      |> delete_session(:pending_2fa)
      |> put_flash(:info, pending["info"] || "Welcome back!")
      |> UserAuth.log_in_user(user, %{"remember_me" => to_string(pending["remember_me"])})
    else
      _ ->
        conn
        |> delete_session(:pending_2fa)
        |> put_flash(:error, "That sign-in expired. Start again.")
        |> redirect(to: ~p"/accounts/login")
    end
  end

  def update_password(conn, %{"user" => user_params} = params) do
    user = conn.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)
    {:ok, {_user, expired_tokens}} = Accounts.update_user_password(user, user_params)
    Audit.security(user, "password_changed", Audit.conn_info(conn))

    # disconnect all existing LiveViews with old sessions
    UserAuth.disconnect_sessions(expired_tokens)

    conn
    |> put_session(:user_return_to, ~p"/accounts/security")
    |> put_flash(:info, "Password updated.")
    |> UserAuth.log_in_user(user, params["user"] || %{})
  end

  def delete(conn, _params) do
    if user = conn.assigns.current_scope && conn.assigns.current_scope.user do
      Audit.security(user, "signed_out", Audit.conn_info(conn))
    end

    conn
    |> put_flash(:info, "Logged out successfully.")
    |> UserAuth.log_out_user()
  end
end
