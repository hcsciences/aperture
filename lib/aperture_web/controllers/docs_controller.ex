defmodule ApertureWeb.DocsController do
  use ApertureWeb, :controller

  alias ApertureWeb.Api.{Guide, Operations}

  def index(conn, _params) do
    groups = Operations.all() |> Enum.chunk_by(& &1.group) |> Enum.map(&{hd(&1).group, &1})

    conn
    |> assign(:page_title, "Developers")
    |> render(:index,
      groups: groups,
      base: ApertureWeb.Endpoint.url(),
      op_count: length(Operations.all())
    )
  end

  def llms(conn, _params) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, Guide.llms_txt(ApertureWeb.Endpoint.url()))
  end
end
