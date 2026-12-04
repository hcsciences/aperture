defmodule Aperture.Posts.CommentLike do
  use Ecto.Schema

  schema "comment_likes" do
    belongs_to :user, Aperture.Accounts.User
    belongs_to :comment, Aperture.Posts.Comment
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
