defmodule Aperture.Stories.StoryView do
  use Ecto.Schema

  schema "story_views" do
    field :reaction, :string
    belongs_to :story, Aperture.Stories.Story
    belongs_to :viewer, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec)
  end
end
