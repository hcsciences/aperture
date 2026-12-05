defmodule ApertureWeb.Plugs.RemoteIp do
  @moduledoc """
  Sets `conn.remote_ip` to the real client address when the request came
  through a trusted reverse proxy, such as Tailscale Serve on the same machine.

  Only connections from a trusted proxy (loopback by default; more can be set
  with `TRUSTED_PROXIES`) may set the address with `X-Forwarded-For`, and the
  right-most untrusted address in that header is used. Anyone connecting
  directly can't spoof it.
  """
  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if trusted?(conn.remote_ip) do
      case forwarded_client(conn) do
        nil -> conn
        ip -> %{conn | remote_ip: ip}
      end
    else
      conn
    end
  end

  defp forwarded_client(conn) do
    conn
    |> Plug.Conn.get_req_header("x-forwarded-for")
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.map(&String.trim/1)
    |> Enum.reverse()
    |> Enum.find_value(fn candidate ->
      case :inet.parse_address(String.to_charlist(candidate)) do
        {:ok, ip} -> if trusted?(ip), do: nil, else: ip
        _ -> nil
      end
    end)
  end

  defp trusted?({127, _, _, _}), do: true
  defp trusted?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp trusted?({0, 0, 0, 0, 0, 65535, 32512, _}), do: true

  defp trusted?(ip) do
    ip in Application.get_env(:aperture, :trusted_proxies, [])
  end
end
