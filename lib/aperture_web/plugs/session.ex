defmodule ApertureWeb.Plugs.Session do
  @moduledoc """
  `Plug.Session` with the cookie's `secure` flag decided at runtime: on when
  the server is reached over HTTPS (`:secure_cookies` config), so the cookie is
  never sent over plain HTTP.
  """
  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, opts) do
    secure = Application.get_env(:aperture, :secure_cookies, false)
    Plug.Session.call(conn, Plug.Session.init(Keyword.put(opts, :secure, secure)))
  end
end
