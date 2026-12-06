defmodule Aperture.Media do
  @moduledoc """
  Media storage and processing.

  Files are stored on local disk under `media_root/0` and served at `/media/*`.
  Every image is auto-rotated, stripped of metadata (EXIF/GPS) and rendered into
  two variants: a `display` rendition (max 1440px long edge) and a 3:4 `thumb`
  used by profile and explore grids. Videos are stored as uploaded; when
  `ffmpeg`/`ffprobe` are available we also extract dimensions, duration and a
  poster frame.

  Sources accepted by `ingest/3`:

    * `{:file, path}` – a local temporary file (e.g. a LiveView or multipart upload)
    * `{:base64, data}` – base64 (optionally a `data:` URI)
    * `{:url, url}` – a public http(s) URL, fetched with SSRF protection
  """

  import Ecto.Query, warn: false

  require Logger
  alias Aperture.Repo
  alias Aperture.Media.Asset
  alias Aperture.Accounts.User

  @max_image_bytes 30 * 1024 * 1024
  @max_video_bytes 300 * 1024 * 1024
  @display_max 1440
  @thumb_size "480x640"

  ## Paths & URLs

  @doc "Absolute directory where media files live."
  def root do
    Application.get_env(:aperture, :media_root) ||
      Path.expand("../../uploads", __DIR__)
  end

  @doc "Public path for a stored media file (relative to the site root)."
  def url(nil), do: nil
  def url("http" <> _ = absolute), do: absolute
  def url(path), do: "/media/" <> path

  def display_url(%Asset{kind: "image"} = a), do: url(a.display_path || a.path)
  def display_url(%Asset{} = a), do: url(a.path)

  def thumb_url(%Asset{kind: "image"} = a), do: url(a.thumb_path || a.display_path || a.path)
  def thumb_url(%Asset{} = a), do: url(a.thumb_path || a.poster_path)

  def poster_url(%Asset{} = a), do: url(a.poster_path || a.thumb_path)

  def max_image_bytes, do: @max_image_bytes
  def max_video_bytes, do: @max_video_bytes

  ## Querying

  def get_user_asset(%User{id: user_id}, id) do
    Repo.get_by(Asset, id: id, user_id: user_id)
  end

  def get_unattached_assets(%User{id: user_id}, ids) when is_list(ids) do
    ids = Enum.map(ids, &to_int/1)

    found =
      from(a in Asset,
        where: a.id in ^ids and a.user_id == ^user_id,
        where: is_nil(a.post_id) and is_nil(a.story_id)
      )
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    if Enum.all?(ids, &Map.has_key?(found, &1)) do
      {:ok, Enum.map(ids, &Map.fetch!(found, &1))}
    else
      {:error, :media_not_found}
    end
  end

  def update_alt_text(%Asset{} = asset, alt_text) do
    asset |> Asset.alt_text_changeset(%{alt_text: alt_text}) |> Repo.update()
  end

  ## Access

  @doc """
  Finds what a stored file belongs to: `{:asset, asset}` for post, story and
  message media, `{:avatar, user}` for profile photos, or `nil`.
  """
  def resolve_path(path) when is_binary(path) do
    query =
      from a in Asset,
        where:
          a.path == ^path or a.display_path == ^path or a.thumb_path == ^path or
            a.poster_path == ^path,
        limit: 1

    case Repo.one(query) do
      %Asset{} = asset ->
        {:asset, asset}

      nil ->
        case Repo.get_by(User, avatar_path: path) do
          %User{} = user -> {:avatar, user}
          nil -> nil
        end
    end
  end

  @doc """
  Decides whether `viewer` (nil when signed out) may open a stored file.
  Returns `{:ok, needed_scope}` (the API token scope this access counts as) or
  `:error`. The owner's own files count too, so a token limited to
  notifications can't read its owner's drafts or message attachments.

  The rules follow what the viewer could see in the app: post media goes with
  the post, story media with the story, message attachments with the
  conversation, highlight covers with the owner's content. Media that isn't
  attached to anything is the uploader's alone. When public viewing is off,
  signed-out people get nothing.
  """
  def authorize(viewer, resolved)

  def authorize(nil, resolved) do
    if Aperture.Server.public_viewing?(), do: authorize_resolved(nil, resolved), else: :error
  end

  def authorize(viewer, resolved), do: authorize_resolved(viewer, resolved)

  defp authorize_resolved(_viewer, nil), do: :error

  defp authorize_resolved(viewer, {:avatar, %User{} = owner}) do
    viewer_id = viewer && viewer.id

    cond do
      viewer_id == owner.id -> {:ok, "content:read"}
      Aperture.Social.blocked_between?(viewer_id, owner.id) -> :error
      true -> {:ok, "content:read"}
    end
  end

  defp authorize_resolved(viewer, {:asset, %Asset{} = asset}) do
    cond do
      viewer && viewer.id == asset.user_id ->
        {:ok, if(in_any_message?(asset.id), do: "messages:read", else: "content:read")}

      asset.post_id && post_visible?(viewer, asset.post_id) ->
        {:ok, "content:read"}

      asset.story_id && story_visible?(viewer, asset.story_id) ->
        {:ok, "content:read"}

      viewer && in_member_conversation?(viewer, asset.id) ->
        {:ok, "messages:read"}

      Aperture.Moderation.admin_may_view_asset?(viewer, asset) ->
        {:ok, "content:read"}

      true ->
        :error
    end
  end

  defp post_visible?(viewer, post_id) do
    case Repo.get(Aperture.Posts.Post, post_id) do
      nil -> false
      post -> Aperture.Posts.can_view_post?(viewer, post)
    end
  end

  defp story_visible?(viewer, story_id) do
    case Repo.get(Aperture.Stories.Story, story_id) do
      nil -> false
      story -> Aperture.Stories.can_view_story?(viewer, story)
    end
  end

  defp in_any_message?(asset_id),
    do: Repo.exists?(from m in Aperture.Messaging.Message, where: m.media_id == ^asset_id)

  defp in_member_conversation?(%User{id: vid}, asset_id) do
    Repo.exists?(
      from m in Aperture.Messaging.Message,
        join: p in Aperture.Messaging.Member,
        on: p.conversation_id == m.conversation_id,
        where: m.media_id == ^asset_id and p.user_id == ^vid
    )
  end

  @doc "The absolute file path for a stored relative path, refusing anything outside the media root."
  def safe_file(path) do
    root = Path.expand(root())
    full = Path.expand(Path.join(root, path))

    if String.starts_with?(full, root <> "/") and File.regular?(full),
      do: {:ok, full},
      else: :error
  end

  @doc "Content type for a stored file, by extension."
  def content_type_for(path) do
    case Path.extname(path) |> String.downcase() do
      ".jpg" -> "image/jpeg"
      ".jpeg" -> "image/jpeg"
      ".png" -> "image/png"
      ".webp" -> "image/webp"
      ".mp4" -> "video/mp4"
      ".mov" -> "video/quicktime"
      ".webm" -> "video/webm"
      _ -> "application/octet-stream"
    end
  end

  ## Ingest

  @doc """
  Stores and processes a media file for `user`. Returns `{:ok, %Asset{}}`.

  Options:
    * `:alt_text` – accessibility description
    * `:poster` – a source (same shapes as `source`) used as a video's cover image
    * `:only` – restrict to `:image` or `:video`
  """
  def ingest(%User{} = user, source, opts \\ []) do
    with {:ok, tmp, cleanup?} <- materialize(source),
         {:ok, kind, content_type, ext} <- sniff(tmp),
         :ok <- check_only(kind, opts[:only]),
         :ok <- check_size(tmp, kind) do
      try do
        do_ingest(user, tmp, kind, content_type, ext, opts)
      after
        if cleanup?, do: File.rm(tmp)
      end
    end
  end

  defp check_only(_kind, nil), do: :ok
  defp check_only(kind, only) when is_atom(only), do: check_only(kind, Atom.to_string(only))
  defp check_only(kind, kind), do: :ok
  defp check_only(_kind, only), do: {:error, "expected a #{only} file"}

  defp do_ingest(user, tmp, "image", _content_type, _ext, opts) do
    base = new_base(user)
    original = base <> "-orig" <> ".jpg"

    with {:ok, img} <- open_image(tmp),
         {:ok, img} <- Image.autorotate(img) |> unwrap_autorotate(),
         {:ok, display} <- Image.thumbnail(img, @display_max, resize: :down),
         {:ok, thumb} <- Image.thumbnail(img, @thumb_size, crop: :attention),
         :ok <- write_image(img, original, quality: 92),
         :ok <- write_image(display, base <> "-display.jpg", quality: 85),
         :ok <- write_image(thumb, base <> "-thumb.jpg", quality: 82) do
      insert_asset(user, %{
        kind: "image",
        # Originals are normalized (rotated, metadata stripped) and re-encoded as JPEG.
        content_type: "image/jpeg",
        path: original,
        display_path: base <> "-display.jpg",
        thumb_path: base <> "-thumb.jpg",
        width: Image.width(img),
        height: Image.height(img),
        byte_size: file_size(Path.join(root(), original)),
        checksum: checksum(tmp),
        alt_text: opts[:alt_text]
      })
    else
      {:error, reason} -> {:error, "could not process image: #{format_reason(reason)}"}
    end
  end

  defp do_ingest(user, tmp, "video", content_type, ext, opts) do
    base = new_base(user)
    path = base <> ext
    dest = Path.join(root(), path)
    File.mkdir_p!(Path.dirname(dest))

    with :ok <- sanitize_video(tmp, dest, ext) do
      store_video(user, dest, base, path, content_type, opts)
    end
  end

  defp store_video(user, dest, base, path, content_type, opts) do
    probe = probe_video(dest)

    poster_path =
      case opts[:poster] do
        nil -> extract_poster(dest, base)
        source -> store_poster(source, base)
      end

    insert_asset(user, %{
      kind: "video",
      content_type: content_type,
      path: path,
      poster_path: poster_path,
      thumb_path: poster_path && thumb_from_poster(poster_path, base),
      width: probe[:width],
      height: probe[:height],
      duration_ms: probe[:duration_ms],
      byte_size: file_size(dest),
      checksum: checksum(dest),
      alt_text: opts[:alt_text]
    })
  end

  @doc "Replaces the poster/cover image of a video asset."
  def set_video_poster(%Asset{kind: "video"} = asset, source) do
    base = Path.rootname(asset.path) <> "-c#{System.unique_integer([:positive])}"

    case store_poster(source, base) do
      nil ->
        {:error, "could not process cover image"}

      poster ->
        thumb = thumb_from_poster(poster, base)
        asset |> Ecto.Changeset.change(poster_path: poster, thumb_path: thumb) |> Repo.update()
    end
  end

  defp insert_asset(user, attrs) do
    %Asset{user_id: user.id}
    |> Ecto.Changeset.change(attrs)
    |> Ecto.Changeset.validate_length(:alt_text, max: 1000)
    |> Repo.insert()
  end

  @doc "Deletes an asset row and its files."
  def delete_asset(%Asset{} = asset) do
    delete_files(asset)
    Repo.delete(asset)
  end

  def delete_files(%Asset{} = a) do
    for p <- [a.path, a.display_path, a.thumb_path, a.poster_path], p do
      File.rm(Path.join(root(), p))
    end

    :ok
  end

  @doc "Removes media uploaded but never attached to a post/story/message after `hours`."
  def purge_orphans(hours \\ 24) do
    cutoff = DateTime.add(DateTime.utc_now(), -hours, :hour)

    referenced_by_messages =
      from(m in Aperture.Messaging.Message, select: m.media_id, where: not is_nil(m.media_id))

    referenced_by_highlights =
      from(h in Aperture.Stories.Highlight,
        select: h.cover_media_id,
        where: not is_nil(h.cover_media_id)
      )

    from(a in Asset,
      where: is_nil(a.post_id) and is_nil(a.story_id) and a.inserted_at < ^cutoff,
      where: a.id not in subquery(referenced_by_messages),
      where: a.id not in subquery(referenced_by_highlights)
    )
    |> Repo.all()
    |> Enum.each(&delete_asset/1)
  end

  @doc "Stores a profile picture and returns the stored path."
  def store_avatar(%User{} = user, source) do
    with {:ok, tmp, cleanup?} <- materialize(source),
         {:ok, "image", _ct, _ext} <- sniff(tmp) do
      try do
        path = "u/#{user.id}/avatar-#{random_id()}.jpg"

        with {:ok, img} <- open_image(tmp),
             {:ok, img} <- Image.autorotate(img) |> unwrap_autorotate(),
             {:ok, img} <- Image.thumbnail(img, "320x320", crop: :attention),
             :ok <- write_image(img, path, quality: 85) do
          {:ok, path}
        end
      after
        if cleanup?, do: File.rm(tmp)
      end
    else
      {:ok, _other, _, _} -> {:error, "avatar must be an image"}
      {:error, reason} -> {:error, format_reason(reason)}
    end
  end

  ## Sources

  defp materialize({:file, path}) do
    if File.regular?(path), do: {:ok, path, false}, else: {:error, "file not found"}
  end

  defp materialize({:base64, data}) when is_binary(data) do
    payload =
      case String.split(data, ",", parts: 2) do
        ["data:" <> _meta, rest] -> rest
        _ -> data
      end

    case Base.decode64(String.replace(payload, ~r/\s/, ""), padding: false) do
      {:ok, bin} -> write_tmp(bin)
      :error -> {:error, "invalid base64 data"}
    end
  end

  defp materialize({:url, url}) when is_binary(url), do: fetch_remote(url)
  defp materialize(_), do: {:error, "unsupported media source"}

  defp write_tmp(bin) do
    if byte_size(bin) > @max_video_bytes do
      {:error, "file too large"}
    else
      tmp = tmp_path()
      File.write!(tmp, bin)
      {:ok, tmp, true}
    end
  end

  defp tmp_path do
    dir = Path.join(System.tmp_dir!(), "aperture")
    File.mkdir_p!(dir)
    Path.join(dir, random_id())
  end

  @doc false
  def fetch_remote(url, redirects_left \\ 3) do
    with {:ok, uri} <- validate_remote_url(url) do
      tmp = tmp_path()
      limit = @max_video_bytes

      result =
        Req.get(URI.to_string(uri),
          redirect: false,
          retry: false,
          receive_timeout: 60_000,
          decode_body: false,
          headers: [{"user-agent", "Aperture/1.0 media fetcher"}],
          into: fn {:data, data}, {req, resp} ->
            size = Req.Response.get_private(resp, :bytes, 0) + byte_size(data)

            if size > limit do
              {:halt, {req, Req.Response.put_private(resp, :too_large, true)}}
            else
              File.write!(tmp, data, [:append])
              {:cont, {req, Req.Response.put_private(resp, :bytes, size)}}
            end
          end
        )

      case result do
        {:ok, %{status: status} = resp} when status in [301, 302, 303, 307, 308] ->
          File.rm(tmp)

          case {Req.Response.get_header(resp, "location"), redirects_left} do
            {[location | _], n} when n > 0 ->
              fetch_remote(URI.merge(uri, location) |> URI.to_string(), n - 1)

            _ ->
              {:error, "too many redirects"}
          end

        {:ok, %{status: 200} = resp} ->
          if Req.Response.get_private(resp, :too_large) do
            File.rm(tmp)
            {:error, "file too large"}
          else
            if File.exists?(tmp), do: {:ok, tmp, true}, else: {:error, "empty response"}
          end

        {:ok, %{status: status}} ->
          File.rm(tmp)
          {:error, "remote server responded with HTTP #{status}"}

        {:error, exception} ->
          File.rm(tmp)
          {:error, "could not fetch URL: #{Exception.message(exception)}"}
      end
    end
  end

  @doc false
  def validate_remote_url(url) do
    uri = URI.parse(url)

    cond do
      uri.scheme not in ["http", "https"] ->
        {:error, "url must be http or https"}

      is_nil(uri.host) or uri.host == "" ->
        {:error, "url must include a host"}

      Application.get_env(:aperture, :allow_private_media_urls, false) ->
        {:ok, uri}

      true ->
        host = String.to_charlist(uri.host)

        addrs =
          for family <- [:inet, :inet6],
              {:ok, list} <- [:inet.getaddrs(host, family)],
              addr <- list,
              do: addr

        cond do
          addrs == [] -> {:error, "could not resolve host"}
          Enum.any?(addrs, &private_address?/1) -> {:error, "url resolves to a private address"}
          true -> {:ok, uri}
        end
    end
  end

  defp private_address?({10, _, _, _}), do: true
  defp private_address?({127, _, _, _}), do: true
  defp private_address?({0, _, _, _}), do: true
  defp private_address?({169, 254, _, _}), do: true
  defp private_address?({172, b, _, _}) when b in 16..31, do: true
  defp private_address?({192, 168, _, _}), do: true
  defp private_address?({100, b, _, _}) when b in 64..127, do: true
  defp private_address?({a, _, _, _}) when a >= 224, do: true
  defp private_address?({0, 0, 0, 0, 0, 0, 0, _}), do: true
  defp private_address?({0, 0, 0, 0, 0, 0xFFFF, _, _}), do: true
  defp private_address?({a, _, _, _, _, _, _, _}) when a >= 0xFC00 and a <= 0xFDFF, do: true
  defp private_address?({a, _, _, _, _, _, _, _}) when a >= 0xFE80 and a <= 0xFEBF, do: true
  defp private_address?(_), do: false

  ## Sniffing

  @doc false
  def sniff(path) do
    header =
      case File.open(path, [:read, :binary], &IO.binread(&1, 64)) do
        {:ok, data} when is_binary(data) -> data
        _ -> <<>>
      end

    case header do
      <<0xFF, 0xD8, 0xFF, _::binary>> ->
        {:ok, "image", "image/jpeg", ".jpg"}

      <<0x89, "PNG", _::binary>> ->
        {:ok, "image", "image/png", ".png"}

      <<"GIF8", _::binary>> ->
        {:ok, "image", "image/gif", ".gif"}

      <<"RIFF", _::binary-size(4), "WEBP", _::binary>> ->
        {:ok, "image", "image/webp", ".webp"}

      <<_::binary-size(4), "ftyp", brand::binary-size(4), _::binary>> ->
        sniff_ftyp(brand)

      <<0x1A, 0x45, 0xDF, 0xA3, _::binary>> ->
        {:ok, "video", "video/webm", ".webm"}

      _ ->
        {:error,
         "unsupported file type (expected JPEG, PNG, GIF, WebP, HEIC, AVIF, MP4, MOV or WebM)"}
    end
  end

  defp sniff_ftyp(brand) when brand in ["heic", "heix", "mif1", "msf1", "hevc", "heim", "heis"],
    do: {:ok, "image", "image/heic", ".heic"}

  defp sniff_ftyp(brand) when brand in ["avif", "avis"], do: {:ok, "image", "image/avif", ".avif"}
  defp sniff_ftyp("qt  "), do: {:ok, "video", "video/quicktime", ".mov"}
  defp sniff_ftyp(_brand), do: {:ok, "video", "video/mp4", ".mp4"}

  defp check_size(path, kind) do
    size = file_size(path)
    max = if kind == "image", do: @max_image_bytes, else: @max_video_bytes

    cond do
      size == 0 -> {:error, "file is empty"}
      size > max -> {:error, "file too large (max #{div(max, 1024 * 1024)} MB for #{kind}s)"}
      true -> :ok
    end
  end

  ## Image helpers

  defp open_image(path) do
    # Read fully into memory so we can delete the temp file right away.
    Image.open(path, access: :random, fail_on: :error)
  end

  defp unwrap_autorotate({:ok, {img, _flags}}), do: {:ok, img}
  defp unwrap_autorotate({:ok, img}), do: {:ok, img}
  defp unwrap_autorotate(other), do: other

  defp write_image(img, rel_path, opts) do
    dest = Path.join(root(), rel_path)
    File.mkdir_p!(Path.dirname(dest))

    img =
      if Image.has_alpha?(img) do
        case Image.flatten(img, background: :white) do
          {:ok, flat} -> flat
          _ -> img
        end
      else
        img
      end

    case Image.write(img, dest, Keyword.merge([strip_metadata: true], opts)) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp store_poster(source, base) do
    with {:ok, tmp, cleanup?} <- materialize(source) do
      try do
        poster = base <> "-poster.jpg"

        with {:ok, img} <- open_image(tmp),
             {:ok, img} <- Image.autorotate(img) |> unwrap_autorotate(),
             {:ok, img} <- Image.thumbnail(img, @display_max, resize: :down),
             :ok <- write_image(img, poster, quality: 85) do
          poster
        else
          _ -> nil
        end
      after
        if cleanup?, do: File.rm(tmp)
      end
    else
      _ -> nil
    end
  end

  defp thumb_from_poster(poster, base) do
    thumb = base <> "-thumb.jpg"

    with {:ok, img} <- open_image(Path.join(root(), poster)),
         {:ok, t} <- Image.thumbnail(img, @thumb_size, crop: :attention),
         :ok <- write_image(t, thumb, quality: 82) do
      thumb
    else
      _ -> nil
    end
  end

  ## Video helpers (optional ffmpeg)

  @doc """
  Rewrites a video without its metadata, so location, device and date tags never
  reach storage. Streams are copied, not re-encoded, and only the first video
  track and the audio tracks are kept: data tracks (where phones put live
  location and other timed metadata), subtitles and chapters are dropped.

  Fails closed: without ffmpeg the video is refused rather than stored as is.
  """
  def sanitize_video(src, dest, ext) do
    case ffmpeg() do
      nil ->
        {:error, "video uploads are turned off: the server needs ffmpeg to remove location data"}

      exe ->
        container_flags = if ext in [".mp4", ".mov"], do: ["-movflags", "+faststart"], else: []

        args =
          ["-y", "-v", "error", "-i", src] ++
            ["-map", "0:v:0", "-map", "0:a?", "-c", "copy"] ++
            ["-map_metadata", "-1", "-map_metadata:s:v", "-1", "-map_metadata:s:a", "-1"] ++
            ["-map_chapters", "-1", "-dn", "-sn", "-fflags", "+bitexact"] ++
            container_flags ++ [dest]

        case System.cmd(exe, args, stderr_to_stdout: true) do
          {_, 0} ->
            :ok

          {out, _} ->
            File.rm(dest)
            Logger.warning("video sanitize failed: #{String.slice(out, 0, 500)}")
            {:error, "could not process video"}
        end
    end
  end

  defp ffprobe,
    do: Application.get_env(:aperture, :ffprobe_path) || System.find_executable("ffprobe")

  @doc "Whether this server can take video uploads (it needs ffmpeg)."
  def video_uploads?, do: not is_nil(ffmpeg())

  defp ffmpeg,
    do: Application.get_env(:aperture, :ffmpeg_path) || System.find_executable("ffmpeg")

  @doc "Whether server-side video processing is available."
  def video_processing?, do: not is_nil(ffmpeg()) and not is_nil(ffprobe())

  defp probe_video(path) do
    with exe when is_binary(exe) <- ffprobe(),
         {out, 0} <-
           System.cmd(exe, [
             "-v",
             "error",
             "-select_streams",
             "v:0",
             "-show_entries",
             "stream=width,height:format=duration",
             "-of",
             "json",
             path
           ]),
         {:ok, json} <- Jason.decode(out) do
      stream = json |> Map.get("streams", []) |> List.first() || %{}
      duration = get_in(json, ["format", "duration"])

      %{
        width: stream["width"],
        height: stream["height"],
        duration_ms: duration && round(String.to_float(duration) * 1000)
      }
    else
      _ -> %{}
    end
  rescue
    _ -> %{}
  end

  defp extract_poster(video, base) do
    with exe when is_binary(exe) <- ffmpeg() do
      tmp = tmp_path() <> ".jpg"

      try do
        case System.cmd(
               exe,
               [
                 "-y",
                 "-v",
                 "error",
                 "-ss",
                 "0.5",
                 "-i",
                 video,
                 "-frames:v",
                 "1",
                 "-q:v",
                 "3",
                 tmp
               ],
               stderr_to_stdout: true
             ) do
          {_, 0} -> store_poster({:file, tmp}, base)
          _ -> nil
        end
      after
        File.rm(tmp)
      end
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  ## Misc

  defp new_base(user) do
    {{y, m, _}, _} = :calendar.universal_time()
    "u/#{user.id}/#{y}/#{String.pad_leading(to_string(m), 2, "0")}/#{random_id()}"
  end

  defp random_id, do: :crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false)

  defp file_size(path) do
    case File.stat(path) do
      {:ok, %{size: s}} -> s
      _ -> 0
    end
  end

  defp checksum(path) do
    File.stream!(path, 65_536)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  defp to_int(i) when is_integer(i), do: i
  defp to_int(s) when is_binary(s), do: String.to_integer(s)

  defp format_reason(r) when is_binary(r), do: r
  defp format_reason(%{message: m}), do: m
  defp format_reason(r), do: inspect(r)
end
