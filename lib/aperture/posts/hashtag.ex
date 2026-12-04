defmodule Aperture.Posts.Hashtag do
  use Ecto.Schema

  @derive {Jason.Encoder, only: [:name, :posts_count]}
  schema "hashtags" do
    field :name, :string
    field :posts_count, :integer, default: 0
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
