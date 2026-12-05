defmodule Aperture.Devices.DeviceGrant do
  @moduledoc "A signed-in app on a device, with its access and refresh tokens (hashed)."
  use Ecto.Schema

  schema "device_grants" do
    field :name, :string
    field :platform, :string, default: "ios"
    field :access_token_hash, :binary, redact: true
    field :access_expires_at, :utc_datetime
    field :refresh_token_hash, :binary, redact: true
    field :previous_refresh_hash, :binary, redact: true
    field :refresh_expires_at, :utc_datetime
    field :last_used_at, :utc_datetime
    field :ip, :string
    field :revoked_at, :utc_datetime
    belongs_to :user, Aperture.Accounts.User
    timestamps(type: :utc_datetime)
  end
end
