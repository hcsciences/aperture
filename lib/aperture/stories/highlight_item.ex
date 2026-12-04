defmodule Aperture.Stories.HighlightItem do
  use Ecto.Schema

  schema "highlight_items" do
    field :position, :integer, default: 0
    belongs_to :highlight, Aperture.Stories.Highlight
    belongs_to :story, Aperture.Stories.Story
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
