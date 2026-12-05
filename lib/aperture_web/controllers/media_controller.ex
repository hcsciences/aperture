defmodule ApertureWeb.MediaController do
  @moduledoc """
  Serves uploaded media, checking on every request that the viewer may see it.

  Browsers are identified by their session cookie; apps and agents by their
  bearer token. A short-lived signed link (`?token=`, minted by the `get_media_link`
  operation) lets an agent hand one file to something that can't send a token,
  such as a vision model. Anything the viewer may not see is a 404, so links
  don't confirm that a file exists.

  Supports HTTP range requests, which Safari needs to play video.
  """
  use ApertureWeb, :controller

  alias Aperture.Media
  alias Aperture.Accounts.Scope

  @link_salt "media link"
  @link_max_age 300

  def show(conn, %{"path" => segments}) do
    path = Enum.join(segments, "/")

    with true <- Enum.all?(segments, &(&1 not in ["", ".", ".."])),
         {:ok, cache} <- authorize(conn, path),
         {:ok, file} <- Media.safe_file(path) do
      send_media(conn, file, Media.content_type_for(path), cache)
    else
      _ -> not_found(conn)
    end
  end

  defp authorize(conn, path) do
    case conn.params["token"] do
      t when is_binary(t) ->
        case Phoenix.Token.verify(ApertureWeb.Endpoint, @link_salt, t, max_age: @link_max_age) do
          {:ok, ^path} -> {:ok, "private, max-age=60"}
          _ -> :error
        end

      _ ->
        scope = conn.assigns[:current_scope]
        viewer = scope && scope.user

        with {:ok, needed} <- Media.authorize(viewer, Media.resolve_path(path)),
             true <- is_nil(scope) or Scope.allows?(scope, needed) do
          {:ok, "private, max-age=300"}
        else
          _ -> :error
        end
    end
  end

  @doc "A link to `path` that works without signing in, for #{@link_max_age} seconds."
  def signed_url(path) do
    token = Phoenix.Token.sign(ApertureWeb.Endpoint, @link_salt, path)
    ApertureWeb.Endpoint.url() <> Media.url(path) <> "?token=" <> URI.encode_www_form(token)
  end

  def link_max_age, do: @link_max_age

  # `file` comes from Media.safe_file/1, which refuses anything outside the
  # media root, and `content_type` from a fixed table of image and video types.
  # sobelow_skip ["XSS.ContentType", "Traversal.SendFile"]
  defp send_media(conn, file, content_type, cache) do
    %File.Stat{size: size} = File.stat!(file)

    conn =
      conn
      |> put_resp_header("cache-control", cache)
      |> put_resp_header("vary", "Cookie, Authorization")
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("content-security-policy", "default-src 'none'; sandbox")
      |> put_resp_header("cross-origin-resource-policy", "same-origin")
      |> put_resp_header("accept-ranges", "bytes")
      |> put_resp_content_type(content_type, nil)

    case range(conn, size) do
      {first, last} ->
        conn
        |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
        |> send_file(206, file, first, last - first + 1)

      :invalid ->
        conn |> put_resp_header("content-range", "bytes */#{size}") |> send_resp(416, "")

      nil ->
        send_file(conn, 200, file)
    end
  end

  defp range(conn, size) do
    case get_req_header(conn, "range") do
      ["bytes=" <> spec | _] ->
        case String.split(spec, "-", parts: 2) do
          ["", suffix] ->
            with {n, ""} when n > 0 <- Integer.parse(suffix),
                 do: {max(size - n, 0), size - 1},
                 else: (_ -> :invalid)

          [first, ""] ->
            with {f, ""} when f < size <- Integer.parse(first),
                 do: {f, size - 1},
                 else: (_ -> :invalid)

          [first, last] ->
            with {f, ""} <- Integer.parse(first),
                 {l, ""} <- Integer.parse(last),
                 true <- f <= l and f < size do
              {f, min(l, size - 1)}
            else
              _ -> :invalid
            end
        end

      _ ->
        nil
    end
  end

  defp not_found(conn) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(404, "Not found")
  end
end
