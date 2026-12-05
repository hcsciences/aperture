defmodule Aperture.MediaPrivacyTest do
  use Aperture.DataCase, async: false

  import Aperture.AccountsFixtures

  alias Aperture.Media

  @moduletag :ffmpeg

  defp tagged_video do
    path = Path.join(System.tmp_dir!(), "aperture-loc-#{System.unique_integer([:positive])}.mov")

    {_, 0} =
      System.cmd(
        "ffmpeg",
        ~w(-y -v error -f lavfi -i testsrc=duration=1:size=64x64:rate=10 -f lavfi -i sine=duration=1) ++
          ~w(-c:v libx264 -pix_fmt yuv420p -c:a aac -shortest) ++
          [
            "-metadata",
            "location=+37.7749-122.4194/",
            "-metadata",
            "com.apple.quicktime.location.ISO6709=+37.7749-122.4194+010.000/",
            "-metadata",
            "com.apple.quicktime.make=Apple",
            "-metadata",
            "creation_time=2019-07-04T12:00:00Z",
            "-movflags",
            "use_metadata_tags",
            path
          ],
        stderr_to_stdout: true
      )

    path
  end

  defp all_tags(path) do
    {out, 0} =
      System.cmd("ffprobe", ~w(-v error -show_entries format_tags:stream_tags -of json) ++ [path])

    json = Jason.decode!(out)

    [get_in(json, ["format", "tags"]) | Enum.map(json["streams"] || [], & &1["tags"])]
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(%{}, &Map.merge/2)
  end

  test "uploaded videos keep no location, device or date metadata" do
    src = tagged_video()
    assert all_tags(src) |> Map.keys() |> Enum.any?(&String.contains?(&1, "location"))

    user = user_fixture()
    assert {:ok, asset} = Media.ingest(user, {:file, src}, only: :video)
    stored = Path.join(Media.root(), asset.path)

    tags = all_tags(stored)
    refute tags |> Map.keys() |> Enum.any?(&String.contains?(&1, "location"))
    refute Map.has_key?(tags, "com.apple.quicktime.make")
    refute Map.has_key?(tags, "creation_time")
    assert asset.width == 64
  end
end
