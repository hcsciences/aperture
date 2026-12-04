defmodule Aperture.Social.CloseFriend do
  use Ecto.Schema

  schema "close_friends" do
    belongs_to :user, Aperture.Accounts.User
    belongs_to :friend, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
