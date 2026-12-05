defmodule ApertureWeb.OAuthController do
  @moduledoc """
  Sign-in for the Aperture apps; see `Aperture.Devices`.

    * `GET /oauth/authorize` (browser, signed in): asks whether to let the app
      use the account.
    * `POST /oauth/authorize`: the answer; sends the browser back to the app
      with a one-time code, or with `error=access_denied`.
    * `POST /oauth/token` (JSON): exchanges a code, or a refresh token, for
      tokens.
    * `POST /oauth/revoke` (JSON): signs the device out.
  """
  use ApertureWeb, :controller

  alias Aperture.{Devices, RateLimit, Server}
  alias Aperture.Accounts.User

  @params ~w(response_type client_id redirect_uri code_challenge code_challenge_method state device_name)

  def authorize(conn, params) do
    user = conn.assigns.current_scope.user

    case Devices.validate_request(params) do
      :ok ->
        if Server.require_two_factor?() and not User.two_factor?(user) do
          conn
          |> put_flash(:error, "This server asks everyone to turn on two-step sign-in first.")
          |> redirect(to: ~p"/accounts/security")
        else
          conn
          |> allow_form_redirect(params["redirect_uri"])
          |> render(:authorize,
            page_title: "Sign in to the app",
            user: user,
            device_name: Devices.device_name(params["device_name"]),
            oauth: Map.take(params, @params)
          )
        end

      # Never redirect to an address that didn't check out.
      {:error, reason} ->
        conn
        |> put_status(400)
        |> render(:error, page_title: "Can't sign in", reason: reason)
    end
  end

  # The consent form's answer is a redirect to the app (aperture://oauth?code=...).
  # Browsers apply the page's `form-action` to that redirect, so this one page
  # also allows the redirect URI's scheme. It's from the allowlist: validated
  # above.
  defp allow_form_redirect(conn, redirect_uri) do
    scheme = URI.parse(redirect_uri).scheme

    case get_resp_header(conn, "content-security-policy") do
      [policy] when is_binary(scheme) ->
        put_resp_header(
          conn,
          "content-security-policy",
          String.replace(policy, "form-action 'self'", "form-action 'self' #{scheme}:")
        )

      _ ->
        conn
    end
  end

  def decide(conn, %{"oauth" => params, "decision" => decision}) do
    user = conn.assigns.current_scope.user

    with :ok <- Devices.validate_request(params),
         false <- Server.require_two_factor?() and not User.two_factor?(user) do
      query =
        case decision do
          "allow" -> %{code: Devices.create_code(user, params)}
          _ -> %{error: "access_denied"}
        end
        |> Map.put(:state, params["state"] || "")

      redirect(conn, external: params["redirect_uri"] <> "?" <> URI.encode_query(query))
    else
      _ ->
        conn
        |> put_status(400)
        |> render(:error, page_title: "Can't sign in", reason: "invalid_request")
    end
  end

  def token(conn, params) do
    info = Aperture.Audit.conn_info(conn)

    with :ok <-
           RateLimit.hit(
             {:oauth_token, RateLimit.client_key(conn.remote_ip)},
             30,
             :timer.minutes(5)
           ),
         {:ok, result} <- grant(params, info) do
      json(conn, %{
        access_token: result.access_token,
        refresh_token: result.refresh_token,
        token_type: "Bearer",
        expires_in: result.expires_in,
        user: ApertureWeb.Api.Serializer.user_summary(result.user)
      })
    else
      {:error, retry_ms} when is_integer(retry_ms) ->
        conn |> put_status(429) |> json(%{error: "slow_down", retry_after_ms: retry_ms})

      {:error, error} ->
        conn |> put_status(400) |> json(%{error: error})
    end
  end

  defp grant(%{"grant_type" => "authorization_code"} = p, info) do
    if p["client_id"] == Devices.client_id(),
      do: Devices.exchange_code(p["code"], p["code_verifier"], p["redirect_uri"], info),
      else: {:error, "invalid_client"}
  end

  defp grant(%{"grant_type" => "refresh_token"} = p, info),
    do: Devices.refresh(p["refresh_token"], info)

  defp grant(_, _), do: {:error, "unsupported_grant_type"}

  def revoke(conn, params) do
    Devices.revoke_token(params["token"])
    # RFC 7009: the answer is the same whether or not the token was valid.
    json(conn, %{})
  end

  @doc "Public facts an app needs before signing in. No account information."
  def server_info(conn, _params) do
    base = ApertureWeb.Endpoint.url()

    json(conn, %{
      software: "aperture",
      version: Application.spec(:aperture, :vsn) |> to_string(),
      api_version: 1,
      name: "Aperture",
      signup_mode: Server.signup_mode(),
      needs_setup: Server.needs_setup?(),
      video_uploads: Aperture.Media.video_uploads?(),
      oauth: %{
        client_id: Devices.client_id(),
        authorize_url: base <> "/oauth/authorize",
        token_url: base <> "/oauth/token",
        revoke_url: base <> "/oauth/revoke",
        redirect_uris: Devices.redirect_uris()
      },
      api_url: base <> "/api/v1",
      signup_url: base <> "/accounts/signup"
    })
  end
end
