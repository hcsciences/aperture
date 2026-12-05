defmodule ApertureWeb.Plugs.OptionalBearer do
  @moduledoc """
  For media requests: when an `Authorization: Bearer` token is sent, it
  identifies the viewer instead of the session cookie. A bad token is refused
  rather than silently ignored.
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    case ApertureWeb.Plugs.ApiAuth.extract_token(conn) do
      nil ->
        conn

      token ->
        case Aperture.Accounts.verify_api_token(token) do
          {:ok, scope} -> assign(conn, :current_scope, scope)
          :error -> conn |> send_resp(401, "") |> halt()
        end
    end
  end
end
