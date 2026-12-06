defmodule ApertureWeb.PushRelayController do
  @moduledoc """
  The push relay: Aperture servers post an encrypted notification and a device
  token, and the relay hands it to Apple with the app developer's key. It can't
  read the notification and keeps nothing: no log of tokens, no storage.

  Only runs where `:apns` is configured (HC Sciences' relay); everywhere else it
  answers 404. Rate limited per device token and per server address.
  """
  use ApertureWeb, :controller

  alias Aperture.Push.APNs
  alias Aperture.RateLimit

  @max_payload 3000

  def create(conn, params) do
    with true <- APNs.configured?() || :not_relay,
         {:ok, token, env, payload, thread} <- validate(params),
         :ok <- limit(conn, token) do
      case APNs.send(token, env, payload, thread) do
        :ok -> json(conn, %{ok: true})
        :unregistered -> conn |> put_status(410) |> json(%{error: "unregistered"})
        {:error, _} -> conn |> put_status(502) |> json(%{error: "apns_failed"})
      end
    else
      :not_relay -> conn |> put_status(404) |> json(%{error: "not_found"})
      {:error, :invalid} -> conn |> put_status(400) |> json(%{error: "invalid"})
      {:error, :rate_limited} -> conn |> put_status(429) |> json(%{error: "rate_limited"})
    end
  end

  defp validate(%{"token" => token, "environment" => env, "payload" => payload} = p)
       when is_binary(token) and env in ["production", "sandbox"] and is_binary(payload) do
    thread = if is_binary(p["thread"]), do: String.slice(p["thread"], 0, 64)

    if Regex.match?(~r/\A[0-9a-f]{64,200}\z/, token) and byte_size(payload) <= @max_payload and
         match?({:ok, _}, Base.decode64(payload)),
       do: {:ok, token, env, payload, thread},
       else: {:error, :invalid}
  end

  defp validate(_), do: {:error, :invalid}

  defp limit(conn, token) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    with :ok <- RateLimit.hit({:push, :token, token}, 60, :timer.minutes(1)),
         :ok <- RateLimit.hit({:push, :server, ip}, 1200, :timer.minutes(1)) do
      :ok
    else
      _ -> {:error, :rate_limited}
    end
  end
end
