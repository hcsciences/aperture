defmodule Aperture.Messaging.Reaction do
  use Ecto.Schema

  schema "message_reactions" do
    field :emoji, :string, default: "❤️"
    belongs_to :message, Aperture.Messaging.Message
    belongs_to :user, Aperture.Accounts.User
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
