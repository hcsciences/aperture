defmodule Aperture.Posts.Save do
  use Ecto.Schema

  schema "saves" do
    belongs_to :user, Aperture.Accounts.User
    belongs_to :post, Aperture.Posts.Post
    belongs_to :collection, Aperture.Posts.Collection
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
