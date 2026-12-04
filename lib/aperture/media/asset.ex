defmodule Aperture.Media.Asset do
  @moduledoc "An uploaded image or video, attached to a post, a story, or a message."
  use Ecto.Schema
  import Ecto.Changeset

  schema "media" do
    field :position, :integer, default: 0
    field :kind, :string
    field :content_type, :string
    field :path, :string
    field :display_path, :string
    field :thumb_path, :string
    field :poster_path, :string
    field :width, :integer
    field :height, :integer
    field :duration_ms, :integer
    field :byte_size, :integer
    field :alt_text, :string
    field :checksum, :string
    belongs_to :user, Aperture.Accounts.User
    belongs_to :post, Aperture.Posts.Post
    belongs_to :story, Aperture.Stories.Story
    timestamps(type: :utc_datetime_usec)
  end

  def alt_text_changeset(asset, attrs) do
    asset
    |> cast(attrs, [:alt_text])
    |> validate_length(:alt_text, max: 1000)
  end

  def image?(%__MODULE__{kind: kind}), do: kind == "image"
  def video?(%__MODULE__{kind: kind}), do: kind == "video"
end
