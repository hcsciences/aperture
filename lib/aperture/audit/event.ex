defmodule Aperture.Audit.Event do
  @moduledoc """
  One entry in a user's activity log: a security event (sign-ins, two-factor
  changes, tokens) or an action an agent token took. Content such as captions
  and messages is never stored here, only what happened and to what.
  """
  use Ecto.Schema

  schema "audit_events" do
    field :category, :string
    field :action, :string
    field :outcome, :string, default: "ok"
    field :target_type, :string
    field :target_id, :integer
    field :ip, :string
    field :user_agent, :string
    field :metadata, :map, default: %{}
    belongs_to :user, Aperture.Accounts.User
    belongs_to :api_token, Aperture.Accounts.ApiToken

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
