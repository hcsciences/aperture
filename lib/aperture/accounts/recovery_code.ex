defmodule Aperture.Accounts.RecoveryCode do
  @moduledoc "A single-use recovery code for when two-factor devices are lost. Stored hashed."
  use Ecto.Schema

  schema "recovery_codes" do
    field :code_hash, :binary, redact: true
    field :used_at, :utc_datetime
    belongs_to :user, Aperture.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
