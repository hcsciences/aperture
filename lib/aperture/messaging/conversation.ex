defmodule Aperture.Messaging.Conversation do
  use Ecto.Schema

  schema "conversations" do
    field :title, :string
    field :is_group, :boolean, default: false
    field :last_message_at, :utc_datetime_usec
    field :unread, :boolean, virtual: true, default: false
    has_many :members, Aperture.Messaging.Member
    has_many :messages, Aperture.Messaging.Message
    many_to_many :users, Aperture.Accounts.User, join_through: Aperture.Messaging.Member
    timestamps(type: :utc_datetime_usec)
  end
end
