defmodule ApertureWeb.Plugs.SecurityHeaders do
  @moduledoc """
  Browser protections for HTML pages:

    * a strict Content Security Policy: scripts only from this server (there
      are no inline scripts), no plugins, no framing, forms and the WebSocket
      only to this server. Inline `style` attributes are allowed because
      LiveView and a few components set them.
    * Phoenix's standard headers (nosniff, frame options, referrer policy).
    * HSTS when the server is reached over HTTPS (`:hsts` config).
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    conn
    |> Phoenix.Controller.put_secure_browser_headers(%{
      "content-security-policy" => policy(),
      "permissions-policy" => "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
      "cross-origin-opener-policy" => "same-origin"
    })
    |> maybe_hsts()
  end

  defp policy do
    url = URI.parse(ApertureWeb.Endpoint.url())
    ws_scheme = if url.scheme == "https", do: "wss", else: "ws"
    port = if url.port in [80, 443, nil], do: "", else: ":#{url.port}"
    socket = "#{ws_scheme}://#{url.host}#{port}"

    dev_frame = if Application.get_env(:aperture, :dev_routes), do: " frame-src 'self';", else: ""

    "default-src 'self'; " <>
      "script-src 'self'; " <>
      "style-src 'self' 'unsafe-inline'; " <>
      "img-src 'self' data: blob:; " <>
      "media-src 'self' blob:; " <>
      "font-src 'self' data:; " <>
      "connect-src 'self' #{socket}; " <>
      "object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" <>
      dev_frame
  end

  defp maybe_hsts(conn) do
    if Application.get_env(:aperture, :hsts, false) do
      put_resp_header(conn, "strict-transport-security", "max-age=31536000")
    else
      conn
    end
  end
end
