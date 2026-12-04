defmodule Aperture.Social.Mute do
  use Ecto.Schema

  schema "mutes" do
    field :mute_posts, :boolean, default: true
    field :mute_stories, :boolean, default: true
    belongs_to :user, Aperture.Accounts.User
    belongs_to :muted, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
