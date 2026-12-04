defmodule Aperture.Social.Block do
  use Ecto.Schema

  schema "blocks" do
    belongs_to :blocker, Aperture.Accounts.User
    belongs_to :blocked, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
