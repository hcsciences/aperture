defmodule Aperture.Push.APNs do
  @moduledoc """
  The relay's side: sends a notification to Apple (APNs) over HTTP/2, signed
  with the app developer's key (a JWT, ES256, reused for 40 minutes as Apple
  asks). Configured by `:apns` (`APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`,
  `APNS_TOPIC`); only the relay has it.
  """

  @hosts %{
    "production" => "https://api.push.apple.com",
    "sandbox" => "https://api.sandbox.push.apple.com"
  }
  @token_ttl_seconds 40 * 60
  @cache {__MODULE__, :jwt}

  def configured?, do: config()[:key_p8] not in [nil, ""]

  @doc """
  Sends one notification. Returns `:ok`, `:unregistered` (Apple says the token
  is no longer valid: the server should forget it) or `{:error, reason}`.
  """
  def send(token, environment, payload, thread \\ nil) do
    cfg = config()

    headers =
      [
        {"authorization", "bearer " <> jwt(cfg)},
        {"apns-topic", cfg[:topic] || "com.hcsciences.tinroll"},
        {"apns-push-type", "alert"},
        {"apns-priority", "10"}
      ] ++ if(thread, do: [{"apns-collapse-id", String.slice(thread, 0, 64)}], else: [])

    body = %{
      aps: %{
        alert: %{title: "Tinroll", body: "New activity"},
        sound: "default",
        "mutable-content": 1,
        "thread-id": thread
      },
      e: payload
    }

    url = Map.fetch!(@hosts, environment) <> "/3/device/" <> token

    case Req.post(
           url,
           [json: body, headers: headers, retry: false, receive_timeout: 10_000] ++
             Application.get_env(:aperture, :apns_req_options,
               connect_options: [protocols: [:http2]]
             )
         ) do
      {:ok, %{status: 200}} ->
        :ok

      {:ok, %{status: 410}} ->
        :unregistered

      {:ok, %{status: 400, body: %{"reason" => r}}}
      when r in ~w(BadDeviceToken DeviceTokenNotForTopic) ->
        :unregistered

      {:ok, %{status: status, body: body}} ->
        {:error, "apns #{status} #{inspect(body)}"}

      {:error, e} ->
        {:error, Exception.message(e)}
    end
  end

  defp jwt(cfg) do
    now = System.system_time(:second)

    case :persistent_term.get(@cache, nil) do
      {token, issued} when now - issued < @token_ttl_seconds ->
        token

      _ ->
        token = sign(cfg, now)
        :persistent_term.put(@cache, {token, now})
        token
    end
  end

  @doc false
  def sign(cfg, now) do
    header = b64(Jason.encode!(%{alg: "ES256", kid: cfg[:key_id]}))
    claims = b64(Jason.encode!(%{iss: cfg[:team_id], iat: now}))
    input = header <> "." <> claims

    [entry] = :public_key.pem_decode(cfg[:key_p8])
    key = :public_key.pem_entry_decode(entry)
    der = :public_key.sign(input, :sha256, key)

    # ECDSA signatures come as DER; a JWT wants r and s, 32 bytes each.
    {:"ECDSA-Sig-Value", r, s} = :public_key.der_decode(:"ECDSA-Sig-Value", der)
    input <> "." <> b64(<<r::unsigned-big-256, s::unsigned-big-256>>)
  end

  defp b64(data), do: Base.url_encode64(data, padding: false)

  defp config, do: Application.get_env(:aperture, :apns, [])
end
