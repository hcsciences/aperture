defmodule Aperture.Push.Subscription do
  @moduledoc "A signed-in app that wants notifications: its device token and its key."
  use Ecto.Schema
  import Ecto.Changeset

  @environments ~w(production sandbox)

  schema "push_subscriptions" do
    field :token, :string
    field :environment, :string, default: "production"
    field :key, Aperture.Encrypted, redact: true
    field :last_error, :string
    belongs_to :user, Aperture.Accounts.User
    belongs_to :device_grant, Aperture.Devices.DeviceGrant
    timestamps(type: :utc_datetime)
  end

  def changeset(sub, attrs) do
    sub
    |> cast(attrs, [:token, :environment, :key])
    |> validate_required([:token, :key])
    |> update_change(:token, &String.downcase/1)
    |> validate_format(:token, ~r/\A[0-9a-f]{64,200}\z/, message: "is not a device token")
    |> validate_inclusion(:environment, @environments)
    |> validate_change(:key, fn :key, key ->
      if byte_size(key) == 32, do: [], else: [key: "must be 32 bytes"]
    end)
  end
end
