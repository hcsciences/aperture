defmodule Aperture.Accounts.Passkey do
  @moduledoc "A WebAuthn credential (passkey) registered as a second factor."
  use Ecto.Schema

  schema "passkeys" do
    field :name, :string
    field :credential_id, :binary
    field :public_key, :binary, redact: true
    field :sign_count, :integer, default: 0
    field :aaguid, :binary
    field :last_used_at, :utc_datetime
    belongs_to :user, Aperture.Accounts.User

    timestamps(type: :utc_datetime)
  end

  @doc "The stored COSE public key, decoded."
  # The binary is one this server wrote; :safe refuses new atoms and functions.
  # sobelow_skip ["Misc.BinToTerm"]
  def cose_key(%__MODULE__{public_key: bin}), do: :erlang.binary_to_term(bin, [:safe])
end
