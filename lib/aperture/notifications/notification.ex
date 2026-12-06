defmodule Aperture.Notifications.Notification do
  use Ecto.Schema

  @types ~w(like comment reply comment_like mention tag follow follow_request follow_accept story_reaction report)

  schema "notifications" do
    field :type, :string
    field :read_at, :utc_datetime_usec
    belongs_to :user, Aperture.Accounts.User
    belongs_to :actor, Aperture.Accounts.User
    belongs_to :post, Aperture.Posts.Post
    belongs_to :comment, Aperture.Posts.Comment
    belongs_to :story, Aperture.Stories.Story
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def types, do: @types
end
