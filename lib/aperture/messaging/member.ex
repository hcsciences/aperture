defmodule Aperture.Messaging.Member do
  use Ecto.Schema

  schema "conversation_members" do
    field :last_read_at, :utc_datetime_usec
    field :muted, :boolean, default: false
    belongs_to :conversation, Aperture.Messaging.Conversation
    belongs_to :user, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec)
  end
end
