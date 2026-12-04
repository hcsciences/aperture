defmodule Aperture.ContentFixtures do
  @moduledoc "Test helpers for media, posts and stories."

  alias Aperture.{Media, Posts, Stories}

  @doc "A small generated JPEG, as bytes."
  def jpeg_bytes(width \\ 64, height \\ 80) do
    {:ok, img} = Image.new(width, height, color: [200, 90, 40])
    {:ok, bytes} = Image.write(img, :memory, suffix: ".jpg")
    bytes
  end

  def jpeg_path do
    path = Path.join(System.tmp_dir!(), "aperture-test-#{System.unique_integer([:positive])}.jpg")
    File.write!(path, jpeg_bytes())
    path
  end

  def media_fixture(user) do
    {:ok, asset} = Media.ingest(user, {:base64, Base.encode64(jpeg_bytes())})
    asset
  end

  def post_fixture(user, attrs \\ %{}) do
    attrs = Map.new(attrs)
    count = Map.get(attrs, :media_count, 1)
    media = for _ <- 1..count, do: media_fixture(user)

    attrs =
      attrs
      |> Map.delete(:media_count)
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.put("media_ids", Enum.map(media, & &1.id))

    {:ok, post} = Posts.create_post(user, attrs)
    post
  end

  def story_fixture(user, attrs \\ %{}) do
    asset = media_fixture(user)
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end) |> Map.put("media_id", asset.id)
    {:ok, story} = Stories.create_story(user, attrs)
    story
  end

  def days_from_now(n), do: DateTime.add(DateTime.utc_now(), n * 86_400, :second)
end
