defmodule Aperture.Devices.DeviceCode do
  @moduledoc "A one-time code from a browser sign-in, exchanged by the app for tokens."
  use Ecto.Schema

  schema "device_codes" do
    field :code_hash, :binary, redact: true
    field :code_challenge, :string
    field :redirect_uri, :string
    field :device_name, :string
    field :expires_at, :utc_datetime
    field :used_at, :utc_datetime
    belongs_to :user, Aperture.Accounts.User
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
