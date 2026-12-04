defmodule ApertureWeb.PageController do
  use ApertureWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
