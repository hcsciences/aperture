defmodule Aperture.Posts.PostTag do
  use Ecto.Schema

  schema "post_tags" do
    field :x, :float
    field :y, :float
    belongs_to :post, Aperture.Posts.Post
    belongs_to :user, Aperture.Accounts.User
    belongs_to :media, Aperture.Media.Asset
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
