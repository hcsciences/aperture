defmodule ApertureWeb.McpTest do
  use ApertureWeb.ConnCase, async: true

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.Accounts

  setup %{conn: conn} do
    user = user_fixture(username: "mcp_agent")

    {:ok, token} =
      Accounts.create_api_token(user, %{
        "name" => "mcp",
        "scopes" => Aperture.Accounts.ApiToken.valid_scopes()
      })

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token.plaintext)
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("content-type", "application/json")

    %{conn: conn, user: user}
  end

  defp rpc(conn, method, params \\ %{}, id \\ 1) do
    conn
    |> post("/mcp", Jason.encode!(%{jsonrpc: "2.0", id: id, method: method, params: params}))
    |> json_response(200)
  end

  test "initialize negotiates a protocol version", %{conn: conn} do
    %{"result" => result} =
      rpc(conn, "initialize", %{
        protocolVersion: "2025-06-18",
        capabilities: %{},
        clientInfo: %{name: "test", version: "1"}
      })

    assert result["protocolVersion"] == "2025-06-18"
    assert result["serverInfo"]["name"] == "aperture"
    assert result["capabilities"]["tools"]
    assert result["instructions"] =~ "display_at"
  end

  test "notifications get 202 with no body", %{conn: conn} do
    conn =
      post(conn, "/mcp", Jason.encode!(%{jsonrpc: "2.0", method: "notifications/initialized"}))

    assert conn.status == 202
  end

  test "tools/list includes post tools with schemas", %{conn: conn} do
    %{"result" => %{"tools" => tools}} = rpc(conn, "tools/list")
    create = Enum.find(tools, &(&1["name"] == "create_post"))
    assert create["inputSchema"]["properties"]["display_at"]
    assert Enum.find(tools, &(&1["name"] == "set_post_date"))
  end

  test "tools/call creates a scheduled post", %{conn: conn, user: user} do
    at = days_from_now(7) |> DateTime.to_iso8601()

    %{"result" => result} =
      rpc(conn, "tools/call", %{
        name: "create_post",
        arguments: %{
          media: [%{data: Base.encode64(jpeg_bytes())}],
          caption: "Next week",
          display_at: at
        }
      })

    refute result["isError"]
    assert %{"is_scheduled" => true, "caption" => "Next week"} = result["structuredContent"]
    assert [%{"type" => "text"}] = result["content"]
    assert [_] = Aperture.Posts.list_scheduled(user)
  end

  test "tool errors come back as isError results", %{conn: conn} do
    %{"result" => result} =
      rpc(conn, "tools/call", %{name: "get_post", arguments: %{id: 999_999}})

    assert result["isError"]
  end

  test "unknown tools and methods are JSON-RPC errors", %{conn: conn} do
    assert %{"error" => %{"code" => _}} = rpc(conn, "tools/call", %{name: "nope", arguments: %{}})
    assert %{"error" => %{"code" => -32601}} = rpc(conn, "no/such/method")
  end

  test "requires a token" do
    conn =
      build_conn() |> put_req_header("content-type", "application/json") |> post("/mcp", "{}")

    assert conn.status == 401
  end

  test "GET is not offered", %{conn: conn} do
    assert conn |> get("/mcp") |> Map.get(:status) == 405
  end
end
