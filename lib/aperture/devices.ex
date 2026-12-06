defmodule Aperture.Devices do
  @moduledoc """
  Sign-in for the Aperture apps (OAuth 2.0 authorization code with PKCE).

  The app opens the server's sign-in page in a browser sheet, so passwords,
  two-step sign-in and passkeys work exactly as on the web and the app never
  sees a password. When the person approves, the server sends the app a
  one-time code (valid 60 seconds), which the app exchanges, with the PKCE
  verifier only it knows, for:

    * an access token (`apa_…`), valid one hour, sent as a bearer token;
    * a refresh token (`apr_…`), valid 90 days from its last use. Each refresh
      replaces both tokens. Presenting a refresh token that was already
      replaced means a copy leaked, so the device is signed out.

  All tokens and codes are stored as SHA-256 hashes. A device acts as its user
  with every permission, like a browser session, and is listed (with a
  sign-out button) on the Login and security page.
  """

  import Ecto.Query

  alias Aperture.{Audit, Repo}
  alias Aperture.Accounts.{Scope, User}
  alias Aperture.Devices.{DeviceCode, DeviceGrant}

  @client_id "aperture-ios"
  @redirect_uris ["aperture://oauth"]
  @code_seconds 60
  @access_seconds 3600
  @refresh_days 90

  def client_id, do: @client_id
  def redirect_uris, do: @redirect_uris
  def access_seconds, do: @access_seconds

  @doc "Checks the parameters an app sends to the authorize page."
  def validate_request(params) do
    cond do
      params["response_type"] != "code" -> {:error, "unsupported_response_type"}
      params["client_id"] != @client_id -> {:error, "unauthorized_client"}
      params["redirect_uri"] not in @redirect_uris -> {:error, "invalid_redirect_uri"}
      params["code_challenge_method"] != "S256" -> {:error, "invalid_request"}
      not valid_challenge?(params["code_challenge"]) -> {:error, "invalid_request"}
      true -> :ok
    end
  end

  # A base64url SHA-256 digest is 43 characters.
  defp valid_challenge?(c) when is_binary(c), do: c =~ ~r/\A[A-Za-z0-9_-]{43}\z/
  defp valid_challenge?(_), do: false

  @doc "A cleaned-up device name for display."
  def device_name(name) when is_binary(name) do
    case name
         |> String.replace(~r/[\x00-\x1F\x7F]/u, "")
         |> String.trim()
         |> String.slice(0, 60) do
      "" -> "iPhone"
      n -> n
    end
  end

  def device_name(_), do: "iPhone"

  @doc "Issues a one-time code after the person approves. Returns the plaintext code."
  def create_code(%User{} = user, params) do
    code = random_token("apc_")

    Repo.insert!(%DeviceCode{
      user_id: user.id,
      code_hash: hash(code),
      code_challenge: params["code_challenge"],
      redirect_uri: params["redirect_uri"],
      device_name: device_name(params["device_name"]),
      expires_at: DateTime.add(DateTime.utc_now(:second), @code_seconds)
    })

    code
  end

  @doc """
  Exchanges a code and its PKCE verifier for tokens. The code is used up in
  the same conditional update that checks it, so it works only once.
  """
  def exchange_code(code, verifier, redirect_uri, info \\ [])

  def exchange_code(code, verifier, redirect_uri, info)
      when is_binary(code) and is_binary(verifier) do
    now = DateTime.utc_now(:second)

    with %DeviceCode{} = dc <- Repo.get_by(DeviceCode, code_hash: hash(code)),
         true <- is_nil(dc.used_at) and DateTime.after?(dc.expires_at, now),
         true <- dc.redirect_uri == redirect_uri,
         true <- Plug.Crypto.secure_compare(challenge(verifier), dc.code_challenge),
         {1, _} <-
           Repo.update_all(from(c in DeviceCode, where: c.id == ^dc.id and is_nil(c.used_at)),
             set: [used_at: now]
           ),
         %User{} = user <- Repo.get(User, dc.user_id) do
      {tokens, grant_attrs} = new_tokens(now)

      grant =
        Repo.insert!(
          struct(
            DeviceGrant,
            Map.merge(grant_attrs, %{user_id: user.id, name: dc.device_name, ip: info[:ip]})
          )
        )

      Audit.security(user, "device_signed_in",
        target_type: "device",
        target_id: grant.id,
        ip: info[:ip],
        user_agent: info[:user_agent],
        metadata: %{name: grant.name}
      )

      {:ok, Map.merge(tokens, %{user: user, grant: grant})}
    else
      _ -> {:error, "invalid_grant"}
    end
  end

  def exchange_code(_, _, _, _), do: {:error, "invalid_request"}

  @doc """
  Replaces a device's tokens. A refresh token that was already replaced signs
  the device out: someone else has a copy.
  """
  def refresh(refresh_token, info \\ [])

  def refresh(refresh_token, info) when is_binary(refresh_token) do
    now = DateTime.utc_now(:second)
    h = hash(refresh_token)

    case Repo.get_by(DeviceGrant, refresh_token_hash: h) do
      %DeviceGrant{revoked_at: nil} = grant ->
        if DateTime.after?(grant.refresh_expires_at, now) do
          {tokens, attrs} = new_tokens(now)

          {n, _} =
            from(g in DeviceGrant,
              where: g.id == ^grant.id and g.refresh_token_hash == ^h and is_nil(g.revoked_at)
            )
            |> Repo.update_all(
              set:
                Map.to_list(attrs) ++
                  [previous_refresh_hash: h, ip: info[:ip], last_used_at: now, updated_at: now]
            )

          if n == 1,
            do: {:ok, Map.merge(tokens, %{user: Repo.get!(User, grant.user_id), grant: grant})},
            else: {:error, "invalid_grant"}
        else
          {:error, "invalid_grant"}
        end

      _ ->
        case Repo.one(
               from g in DeviceGrant,
                 where: g.previous_refresh_hash == ^h and is_nil(g.revoked_at),
                 preload: :user
             ) do
          %DeviceGrant{} = grant ->
            revoke(grant, "device_token_reused")
            {:error, "invalid_grant"}

          nil ->
            {:error, "invalid_grant"}
        end
    end
  end

  def refresh(_, _), do: {:error, "invalid_request"}

  defp new_tokens(now) do
    access = random_token("apa_")
    refresh = random_token("apr_")

    {%{
       access_token: access,
       refresh_token: refresh,
       expires_in: @access_seconds
     },
     %{
       access_token_hash: hash(access),
       access_expires_at: DateTime.add(now, @access_seconds),
       refresh_token_hash: hash(refresh),
       refresh_expires_at: DateTime.add(now, @refresh_days * 86_400)
     }}
  end

  @doc "The scope for a valid access token: the device acts as its user."
  def verify_access_token("apa_" <> _ = token) do
    now = DateTime.utc_now(:second)

    query =
      from g in DeviceGrant,
        join: u in assoc(g, :user),
        where: g.access_token_hash == ^hash(token) and is_nil(g.revoked_at),
        where: is_nil(u.suspended_at),
        where: g.access_expires_at > ^now,
        select: {g, u}

    case Repo.one(query) do
      {grant, user} ->
        if is_nil(grant.last_used_at) or DateTime.diff(now, grant.last_used_at) > 60 do
          from(g in DeviceGrant, where: g.id == ^grant.id)
          |> Repo.update_all(set: [last_used_at: now])
        end

        {:ok, %Scope{user: user, device: grant, scopes: :all}}

      nil ->
        :error
    end
  end

  def verify_access_token(_), do: :error

  @doc "Signs out the device that holds this access or refresh token (sign-out from the app)."
  def revoke_token(token) when is_binary(token) do
    h = hash(token)

    case Repo.one(
           from g in DeviceGrant,
             where:
               (g.access_token_hash == ^h or g.refresh_token_hash == ^h) and is_nil(g.revoked_at),
             preload: :user
         ) do
      %DeviceGrant{} = grant -> revoke(grant, "device_signed_out")
      nil -> :ok
    end
  end

  def revoke_token(_), do: :ok

  @doc "Signed-in devices for the Login and security page."
  def list_devices(%User{id: uid}) do
    now = DateTime.utc_now(:second)

    from(g in DeviceGrant,
      where: g.user_id == ^uid and is_nil(g.revoked_at) and g.refresh_expires_at > ^now,
      order_by: [desc: g.last_used_at, desc: g.inserted_at]
    )
    |> Repo.all()
  end

  @doc "Signs out one of the user's devices."
  def revoke_device(%User{id: uid}, id) do
    case Repo.get_by(DeviceGrant, id: id, user_id: uid) |> Repo.preload(:user) do
      %DeviceGrant{revoked_at: nil} = grant -> revoke(grant, "device_signed_out")
      _ -> {:error, :not_found}
    end
  end

  @doc "Signs out every device (after a password change or reset). Returns how many."
  def revoke_all(%User{id: uid}) do
    {n, _} =
      from(g in DeviceGrant, where: g.user_id == ^uid and is_nil(g.revoked_at))
      |> Repo.update_all(set: [revoked_at: DateTime.utc_now(:second)])

    n
  end

  defp revoke(%DeviceGrant{} = grant, action) do
    {:ok, grant} =
      grant |> Ecto.Changeset.change(revoked_at: DateTime.utc_now(:second)) |> Repo.update()

    Audit.security(grant.user, action,
      target_type: "device",
      target_id: grant.id,
      metadata: %{name: grant.name}
    )

    :ok
  end

  @doc "Removes used and expired codes and long-dead devices (hourly)."
  def prune do
    now = DateTime.utc_now(:second)
    Repo.delete_all(from c in DeviceCode, where: c.expires_at < ^now)

    Repo.delete_all(
      from g in DeviceGrant,
        where: g.refresh_expires_at < ^now or g.revoked_at < ^DateTime.add(now, -30 * 86_400)
    )

    :ok
  end

  defp random_token(prefix),
    do: prefix <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  defp hash(token), do: :crypto.hash(:sha256, token)

  defp challenge(verifier),
    do: :crypto.hash(:sha256, verifier) |> Base.url_encode64(padding: false)
end
