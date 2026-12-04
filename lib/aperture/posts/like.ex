defmodule Aperture.Posts.Like do
  use Ecto.Schema

  schema "likes" do
    belongs_to :user, Aperture.Accounts.User
    belongs_to :post, Aperture.Posts.Post
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
