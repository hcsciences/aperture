defmodule ApertureWeb.DeviceSignInTest do
  use ApertureWeb.ConnCase, async: false

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures
  import Phoenix.LiveViewTest

  alias Aperture.{Accounts, Devices, Repo, Server}

  @verifier "a-very-long-pkce-verifier-string-with-enough-entropy-1234567890"

  defp challenge, do: :crypto.hash(:sha256, @verifier) |> Base.url_encode64(padding: false)

  defp authorize_params(overrides \\ %{}) do
    Map.merge(
      %{
        "response_type" => "code",
        "client_id" => "aperture-ios",
        "redirect_uri" => "aperture://oauth",
        "code_challenge" => challenge(),
        "code_challenge_method" => "S256",
        "state" => "xyz",
        "device_name" => "Greg's iPhone"
      },
      overrides
    )
  end

  defp approve(conn, user) do
    conn =
      conn
      |> log_in_user(user)
      |> post(~p"/oauth/authorize", %{"oauth" => authorize_params(), "decision" => "allow"})

    location = redirected_to(conn)
    assert "aperture://oauth?" <> query = location
    URI.decode_query(query)
  end

  defp exchange(code, verifier \\ @verifier) do
    build_conn()
    |> put_req_header("accept", "application/json")
    |> post(~p"/oauth/token", %{
      "grant_type" => "authorization_code",
      "client_id" => "aperture-ios",
      "redirect_uri" => "aperture://oauth",
      "code" => code,
      "code_verifier" => verifier
    })
  end

  defp refresh(token) do
    build_conn()
    |> put_req_header("accept", "application/json")
    |> post(~p"/oauth/token", %{"grant_type" => "refresh_token", "refresh_token" => token})
  end

  defp api(token, path) do
    build_conn() |> put_req_header("authorization", "Bearer " <> token) |> get(path)
  end

  test "server info is public and names the sign-in endpoints" do
    body = build_conn() |> get(~p"/api/v1/server") |> json_response(200)
    assert body["software"] == "aperture"
    assert body["oauth"]["client_id"] == "aperture-ios"
    assert body["oauth"]["token_url"] =~ "/oauth/token"
    refute Map.has_key?(body, "users")
  end

  test "signed-out people sign in first and come back to the question", %{conn: conn} do
    conn = get(conn, ~p"/oauth/authorize?#{authorize_params()}")
    assert redirected_to(conn) == ~p"/accounts/login"
    assert get_session(conn, :user_return_to) =~ "/oauth/authorize?"
  end

  test "the question names the device and account", %{conn: conn} do
    user = user_fixture(username: "greg")

    conn =
      conn
      |> log_in_user(user)
      |> get(~p"/oauth/authorize?#{authorize_params()}")

    html = html_response(conn, 200)
    assert html =~ "Greg&#39;s iPhone"
    assert html =~ "@greg"

    # The answer redirects to the app, so this page alone may send a form there.
    [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "form-action 'self' aperture:;"
  end

  test "an unknown redirect address is refused, never followed", %{conn: conn} do
    conn =
      conn
      |> log_in_user(user_fixture())
      |> get(
        ~p"/oauth/authorize?#{authorize_params(%{"redirect_uri" => "https://evil.example/cb"})}"
      )

    assert html_response(conn, 400) =~ "invalid_redirect_uri"
  end

  test "cancel sends the app an error", %{conn: conn} do
    conn =
      conn
      |> log_in_user(user_fixture())
      |> post(~p"/oauth/authorize", %{"oauth" => authorize_params(), "decision" => "deny"})

    assert redirected_to(conn) == "aperture://oauth?error=access_denied&state=xyz"
  end

  test "the whole flow: code, tokens, API, media, refresh, sign out", %{conn: conn} do
    user = user_fixture()
    post = post_fixture(user)
    [asset] = Repo.preload(post, :media).media

    %{"code" => code, "state" => "xyz"} = approve(conn, user)

    # The wrong verifier fails and doesn't use up the code...
    assert %{"error" => "invalid_grant"} = code |> exchange("nope") |> json_response(400)

    body = code |> exchange() |> json_response(200)

    assert %{"access_token" => "apa_" <> _ = access, "refresh_token" => "apr_" <> _ = refresh} =
             body

    assert body["expires_in"] == 3600
    assert body["user"]["username"] == user.username

    # ...but a code works once.
    assert %{"error" => "invalid_grant"} = code |> exchange() |> json_response(400)

    assert %{"username" => _} = access |> api(~p"/api/v1/me") |> json_response(200)
    assert access |> api(Aperture.Media.url(asset.display_path)) |> response(200)

    [device] = Devices.list_devices(user)
    assert device.name == "Greg's iPhone"
    refute device.access_token_hash == access

    # Refreshing replaces both tokens.
    new = refresh |> refresh() |> json_response(200)
    assert new["access_token"] != access
    assert access |> api(~p"/api/v1/me") |> response(401)
    assert new["access_token"] |> api(~p"/api/v1/me") |> response(200)

    # The replaced refresh token showing up again means a copy leaked.
    assert %{"error" => "invalid_grant"} = refresh |> refresh() |> json_response(400)
    assert new["access_token"] |> api(~p"/api/v1/me") |> response(401)
    assert Devices.list_devices(user) == []
  end

  test "sign out from the app revokes the device" do
    user = user_fixture()
    %{"code" => code} = approve(build_conn(), user)

    %{"access_token" => access, "refresh_token" => refresh} =
      code |> exchange() |> json_response(200)

    build_conn() |> post(~p"/oauth/revoke", %{"token" => refresh}) |> json_response(200)
    assert access |> api(~p"/api/v1/me") |> response(401)
  end

  test "changing the password signs phones out" do
    user = user_fixture()
    %{"code" => code} = approve(build_conn(), user)
    %{"access_token" => access} = code |> exchange() |> json_response(200)

    {:ok, _} =
      Accounts.update_user_password(user, %{
        password: "a different passphrase",
        password_confirmation: "a different passphrase"
      })

    assert access |> api(~p"/api/v1/me") |> response(401)
  end

  test "required two-step sign-in applies to apps too", %{conn: conn} do
    {:ok, _} = Server.update_settings(%{require_two_factor: true})

    conn =
      conn |> log_in_user(user_fixture()) |> get(~p"/oauth/authorize?#{authorize_params()}")

    assert redirected_to(conn) == ~p"/accounts/security"
  end

  test "the security page lists the phone and can sign it out", %{conn: conn} do
    user = user_fixture()
    %{"code" => code} = approve(build_conn(), user)
    %{"access_token" => access} = code |> exchange() |> json_response(200)
    [device] = Devices.list_devices(user)

    {:ok, lv, _} = conn |> log_in_user(user) |> live(~p"/accounts/security")

    lv
    |> element("#device-#{device.id} button", "Sign out")
    |> render_click()

    assert access |> api(~p"/api/v1/me") |> response(401)
  end
end
