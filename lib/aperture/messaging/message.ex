defmodule Aperture.Messaging.Message do
  use Ecto.Schema
  import Ecto.Changeset

  schema "messages" do
    field :body, :string
    belongs_to :conversation, Aperture.Messaging.Conversation
    belongs_to :sender, Aperture.Accounts.User
    belongs_to :shared_post, Aperture.Posts.Post
    belongs_to :story, Aperture.Stories.Story
    belongs_to :media, Aperture.Media.Asset
    has_many :reactions, Aperture.Messaging.Reaction
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [:body])
    |> update_change(:body, &String.trim/1)
    |> validate_length(:body, max: 4000)
    |> then(fn cs ->
      if blank?(get_field(cs, :body)) and is_nil(get_field(cs, :shared_post_id)) and
           is_nil(get_field(cs, :media_id)) do
        add_error(cs, :body, "can't be blank")
      else
        cs
      end
    end)
  end

  defp blank?(nil), do: true
  defp blank?(s), do: String.trim(s) == ""
end
