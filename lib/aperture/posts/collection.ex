defmodule Aperture.Posts.Collection do
  use Ecto.Schema
  import Ecto.Changeset

  schema "collections" do
    field :name, :string
    belongs_to :user, Aperture.Accounts.User
    has_many :saves, Aperture.Posts.Save
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(collection, attrs) do
    collection
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 60)
    |> unique_constraint([:user_id, :name], message: "already exists")
  end
end
