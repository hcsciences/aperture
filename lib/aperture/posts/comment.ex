defmodule Aperture.Posts.Comment do
  use Ecto.Schema
  import Ecto.Changeset

  schema "comments" do
    field :body, :string
    field :likes_count, :integer, default: 0
    field :replies_count, :integer, default: 0
    field :pinned_at, :utc_datetime_usec
    field :liked_by_viewer, :boolean, virtual: true, default: false
    belongs_to :post, Aperture.Posts.Post
    belongs_to :user, Aperture.Accounts.User
    belongs_to :parent, __MODULE__
    has_many :replies, __MODULE__, foreign_key: :parent_id
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(comment, attrs) do
    comment
    |> cast(attrs, [:body])
    |> update_change(:body, &String.trim/1)
    |> validate_required([:body])
    |> validate_length(:body, max: 2200)
  end
end
