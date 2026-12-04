defmodule ApertureWeb.Plugs.ApiAuth do
  @moduledoc """
  Authenticates API and MCP requests with a bearer token
  (`Authorization: Bearer apt_...`). Tokens are created at /accounts/api-tokens.
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    with token when is_binary(token) <- extract_token(conn),
         {:ok, scope} <- Aperture.Accounts.verify_api_token(token) do
      assign(conn, :current_scope, scope)
    else
      _ -> unauthorized(conn)
    end
  end

  def extract_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token | _] -> String.trim(token)
      ["bearer " <> token | _] -> String.trim(token)
      _ -> conn |> get_req_header("x-api-key") |> List.first()
    end
  end

  def unauthorized(conn) do
    body =
      Jason.encode!(%{
        error: %{
          code: "unauthorized",
          message:
            "Missing or invalid API token. Create one at #{ApertureWeb.Endpoint.url()}/accounts/api-tokens " <>
              "and send it as `Authorization: Bearer <token>`."
        }
      })

    conn
    |> put_resp_header("www-authenticate", ~s(Bearer realm="aperture"))
    |> put_resp_content_type("application/json")
    |> send_resp(401, body)
    |> halt()
  end
end
