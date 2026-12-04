defmodule Aperture.Social.Follow do
  use Ecto.Schema

  schema "follows" do
    field :status, :string, default: "accepted"
    field :favorite, :boolean, default: false
    belongs_to :follower, Aperture.Accounts.User
    belongs_to :followee, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec)
  end
end
