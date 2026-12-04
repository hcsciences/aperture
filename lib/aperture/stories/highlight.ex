defmodule Aperture.Stories.Highlight do
  use Ecto.Schema
  import Ecto.Changeset

  schema "highlights" do
    field :title, :string
    field :position, :integer, default: 0
    belongs_to :user, Aperture.Accounts.User
    belongs_to :cover_media, Aperture.Media.Asset
    has_many :items, Aperture.Stories.HighlightItem, preload_order: [asc: :position]
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(highlight, attrs) do
    highlight
    |> cast(attrs, [:title, :position])
    |> update_change(:title, &String.trim/1)
    |> validate_required([:title])
    |> validate_length(:title, max: 32)
  end
end
