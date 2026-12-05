defmodule Aperture.TwoFactor do
  @moduledoc """
  Second factors: an authenticator app (TOTP), passkeys (WebAuthn) and
  single-use recovery codes.

  TOTP secrets are encrypted at rest (`Aperture.Encrypted`), and a code can't
  be used twice. Recovery codes are stored as hashes. Passkeys are checked with
  `Wax` against this server's origin, so a phishing site can't use them.
  """
  import Ecto.Query

  alias Aperture.Repo
  alias Aperture.Audit
  alias Aperture.Accounts.{User, Passkey, RecoveryCode}

  @issuer "Aperture"
  @recovery_count 10

  ## Authenticator app (TOTP)

  @doc "A fresh secret for setting up an authenticator app."
  def new_totp_secret, do: NimbleTOTP.secret()

  @doc "The otpauth:// URI an authenticator app scans."
  def totp_uri(%User{username: username}, secret) do
    host = ApertureWeb.Endpoint.host()
    NimbleTOTP.otpauth_uri("#{@issuer} (#{host}):#{username}", secret, issuer: @issuer)
  end

  @doc "The setup QR code, as an SVG string."
  def qr_svg(text) do
    text |> EQRCode.encode() |> EQRCode.svg(width: 200, background_color: "#ffffff")
  end

  @doc """
  Turns on the authenticator app once the user proves it works with a code.
  Returns `{:ok, user, recovery_codes}`. The codes are shown once, and are nil
  when the user already had codes from an earlier second factor.
  """
  def enable_totp(%User{} = user, secret, code) do
    if NimbleTOTP.valid?(secret, normalize_code(code)) do
      Repo.transact(fn ->
        {:ok, user} =
          user
          |> Ecto.Changeset.change(
            totp_secret: secret,
            totp_enabled_at: DateTime.utc_now(:second),
            totp_last_used_at: DateTime.utc_now(:second)
          )
          |> Repo.update()

        codes = ensure_recovery_codes(user)
        Audit.security(user, "totp_enabled")
        {:ok, {user, codes}}
      end)
      |> case do
        {:ok, {user, codes}} -> {:ok, user, codes}
        other -> other
      end
    else
      {:error, :invalid_code}
    end
  end

  def disable_totp(%User{} = user) do
    {:ok, user} =
      user
      |> Ecto.Changeset.change(totp_secret: nil, totp_enabled_at: nil, totp_last_used_at: nil)
      |> Repo.update()

    maybe_drop_recovery_codes(user)
    Audit.security(user, "totp_disabled")
    {:ok, user}
  end

  @doc """
  Checks a code from the authenticator app. Each code is accepted once: the
  check and the "used" mark are one conditional update, so two attempts with
  the same code can't both succeed, even at the same moment.
  """
  def verify_totp(%User{id: id}, code) do
    case Repo.get(User, id) do
      %User{totp_enabled_at: %DateTime{}, totp_secret: secret} = user when is_binary(secret) ->
        check_totp(user, secret, normalize_code(code))

      _ ->
        :error
    end
  end

  defp check_totp(user, secret, code) do
    now = System.os_time(:second)

    # Accept the previous 30-second window too, for clock drift.
    case Enum.find([now, now - 30], &NimbleTOTP.valid?(secret, code, time: &1)) do
      nil ->
        :error

      t ->
        window_start = DateTime.from_unix!(t - rem(t, 30))

        {n, _} =
          from(u in User,
            where: u.id == ^user.id,
            where: is_nil(u.totp_last_used_at) or u.totp_last_used_at < ^window_start
          )
          |> Repo.update_all(set: [totp_last_used_at: DateTime.utc_now(:second)])

        if n == 1, do: :ok, else: :error
    end
  end

  defp normalize_code(code), do: code |> to_string() |> String.replace(~r/\s/, "")

  ## Recovery codes

  @doc "Replaces the user's recovery codes with new ones. Returns them (shown once)."
  def regenerate_recovery_codes(%User{} = user) do
    from(c in RecoveryCode, where: c.user_id == ^user.id) |> Repo.delete_all()
    codes = insert_recovery_codes(user)
    Audit.security(user, "recovery_codes_regenerated")
    codes
  end

  defp ensure_recovery_codes(user) do
    if remaining_recovery_codes(user) > 0, do: nil, else: insert_recovery_codes(user)
  end

  defp insert_recovery_codes(user) do
    now = DateTime.utc_now(:second)

    codes =
      for _ <- 1..@recovery_count do
        raw = :crypto.strong_rand_bytes(7) |> Base.encode32(case: :lower, padding: false)
        String.slice(raw, 0, 5) <> "-" <> String.slice(raw, 5, 5)
      end

    Repo.insert_all(
      RecoveryCode,
      Enum.map(codes, &%{user_id: user.id, code_hash: hash_code(&1), inserted_at: now})
    )

    codes
  end

  def remaining_recovery_codes(%User{id: id}) do
    Repo.aggregate(from(c in RecoveryCode, where: c.user_id == ^id and is_nil(c.used_at)), :count)
  end

  @doc "Uses up a recovery code. Returns `:ok` or `:error`."
  def use_recovery_code(%User{id: id} = user, code) do
    hash = hash_code(code)

    {n, _} =
      from(c in RecoveryCode,
        where: c.user_id == ^id and c.code_hash == ^hash and is_nil(c.used_at)
      )
      |> Repo.update_all(set: [used_at: DateTime.utc_now(:second)])

    if n == 1 do
      Audit.security(user, "recovery_code_used",
        metadata: %{remaining: remaining_recovery_codes(user)}
      )

      :ok
    else
      :error
    end
  end

  defp hash_code(code) do
    normalized = code |> to_string() |> String.downcase() |> String.replace(~r/[^a-z0-9]/, "")
    :crypto.hash(:sha256, normalized)
  end

  defp maybe_drop_recovery_codes(user) do
    user = Repo.reload!(user)

    unless User.two_factor?(user) do
      from(c in RecoveryCode, where: c.user_id == ^user.id) |> Repo.delete_all()
    end
  end

  ## Passkeys (WebAuthn)

  defp wax_opts do
    url = ApertureWeb.Endpoint.url()
    [origin: url, rp_id: URI.parse(url).host]
  end

  def list_passkeys(%User{id: id}) do
    from(p in Passkey, where: p.user_id == ^id, order_by: [asc: p.inserted_at]) |> Repo.all()
  end

  @doc """
  Starts registering a passkey. Returns `{challenge, options}`: keep the
  challenge on the server and send the options to the browser.
  """
  def registration_challenge(%User{} = user) do
    challenge = Wax.new_registration_challenge(wax_opts() ++ [attestation: "none"])

    options = %{
      challenge: b64(challenge.bytes),
      rp: %{id: challenge.rp_id, name: @issuer},
      user: %{
        id: b64("aperture-user-#{user.id}"),
        name: user.username,
        displayName: user.name || user.username
      },
      excludeCredentials:
        Enum.map(list_passkeys(user), &%{type: "public-key", id: b64(&1.credential_id)})
    }

    {challenge, options}
  end

  @doc "Finishes registering a passkey from the browser's response."
  def register_passkey(%User{} = user, challenge, %{} = response, name) do
    with {:ok, attestation} <- unb64(response["attestationObject"]),
         {:ok, client_data} <- unb64(response["clientDataJSON"]),
         {:ok, {auth_data, _}} <- Wax.register(attestation, client_data, challenge) do
      cred = auth_data.attested_credential_data

      result =
        %Passkey{
          user_id: user.id,
          name: name |> to_string() |> String.trim() |> String.slice(0, 60) |> default_name(),
          credential_id: cred.credential_id,
          public_key: :erlang.term_to_binary(cred.credential_public_key),
          sign_count: auth_data.sign_count,
          aaguid: cred.aaguid
        }
        |> Repo.insert()

      with {:ok, passkey} <- result do
        codes = ensure_recovery_codes(user)
        Audit.security(user, "passkey_added", target_type: "passkey", target_id: passkey.id)
        {:ok, passkey, codes}
      end
    else
      {:error, %{__exception__: true} = e} -> {:error, Exception.message(e)}
      {:error, reason} -> {:error, reason}
      :error -> {:error, :invalid_response}
    end
  end

  defp default_name(""), do: "Passkey"
  defp default_name(n), do: n

  def delete_passkey(%User{id: uid} = user, id) do
    case Repo.get_by(Passkey, id: id, user_id: uid) do
      nil ->
        {:error, :not_found}

      passkey ->
        Repo.delete!(passkey)
        maybe_drop_recovery_codes(user)
        Audit.security(user, "passkey_removed", target_type: "passkey", target_id: passkey.id)
        :ok
    end
  end

  @doc "Starts a passkey sign-in check for `user`. Returns `{challenge, options}`."
  def authentication_challenge(%User{} = user) do
    passkeys = list_passkeys(user)
    allow = Enum.map(passkeys, &{&1.credential_id, Passkey.cose_key(&1)})
    challenge = Wax.new_authentication_challenge(wax_opts() ++ [allow_credentials: allow])

    options = %{
      challenge: b64(challenge.bytes),
      rpId: challenge.rp_id,
      allowCredentials: Enum.map(passkeys, &%{type: "public-key", id: b64(&1.credential_id)}),
      userVerification: "preferred"
    }

    {challenge, options}
  end

  @doc "Checks the browser's passkey response. Returns `:ok` or `:error`."
  def verify_passkey(%User{id: uid} = user, challenge, %{} = response) do
    with {:ok, raw_id} <- unb64(response["rawId"]),
         %Passkey{} = passkey <- Repo.get_by(Passkey, user_id: uid, credential_id: raw_id),
         {:ok, auth_data_bin} <- unb64(response["authenticatorData"]),
         {:ok, sig} <- unb64(response["signature"]),
         {:ok, client_data} <- unb64(response["clientDataJSON"]),
         {:ok, auth_data} <-
           Wax.authenticate(raw_id, auth_data_bin, sig, client_data, challenge, [
             {raw_id, Passkey.cose_key(passkey)}
           ]),
         :ok <- check_sign_count(passkey, auth_data.sign_count) do
      passkey
      |> Ecto.Changeset.change(
        sign_count: auth_data.sign_count,
        last_used_at: DateTime.utc_now(:second)
      )
      |> Repo.update!()

      _ = user
      :ok
    else
      _ -> :error
    end
  end

  # A counter that goes backwards suggests a cloned authenticator. Synced
  # passkeys always report 0, which is allowed.
  defp check_sign_count(%Passkey{sign_count: old}, new) when new == 0 and old == 0, do: :ok
  defp check_sign_count(%Passkey{sign_count: old}, new) when new > old, do: :ok
  defp check_sign_count(_, _), do: :error

  defp b64(bin), do: Base.url_encode64(bin, padding: false)

  defp unb64(nil), do: :error
  defp unb64(s) when is_binary(s), do: Base.url_decode64(s, padding: false)
  defp unb64(_), do: :error
end
