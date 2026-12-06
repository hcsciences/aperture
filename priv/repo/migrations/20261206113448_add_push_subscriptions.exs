defmodule Aperture.Repo.Migrations.AddPushSubscriptions do
  use Ecto.Migration

  def change do
    # A signed-in app that wants notifications: its APNs device token and the key
    # it made for this server (encrypted at rest). Notifications are encrypted with
    # that key before they leave the server, so the push relay and Apple only ever
    # carry ciphertext. Signing the device out removes it.
    create table(:push_subscriptions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :device_grant_id, references(:device_grants, on_delete: :delete_all), null: false
      add :token, :string, null: false
      add :environment, :string, null: false, default: "production"
      add :key, :binary, null: false
      add :last_error, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:push_subscriptions, [:token])
    create unique_index(:push_subscriptions, [:device_grant_id])
    create index(:push_subscriptions, [:user_id])
  end
end
