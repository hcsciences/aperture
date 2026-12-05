defmodule Aperture.Accounts.Invite do
  @moduledoc """
  A single-use invite link. Only a hash of the link's token is stored.
  """
  use Ecto.Schema

  schema "invites" do
    field :token_hash, :binary, redact: true
    field :note, :string
    field :expires_at, :utc_datetime
    field :used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :plaintext, :string, virtual: true, redact: true
    belongs_to :created_by, Aperture.Accounts.User
    belongs_to :used_by, Aperture.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def hash(token), do: :crypto.hash(:sha256, token)

  def usable?(%__MODULE__{used_at: nil, revoked_at: nil, expires_at: exp}),
    do: DateTime.compare(exp, DateTime.utc_now()) == :gt

  def usable?(_), do: false
end
