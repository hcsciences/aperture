defmodule Aperture.Repo.Migrations.AddDeviceSignIn do
  use Ecto.Migration

  def change do
    # One-time codes handed to the app at the end of a browser sign-in
    # (OAuth 2.0 authorization code with PKCE). Stored hashed, valid 60 s.
    create table(:device_codes) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :code_hash, :binary, null: false
      add :code_challenge, :string, null: false
      add :redirect_uri, :string, null: false
      add :device_name, :string, null: false
      add :expires_at, :utc_datetime, null: false
      add :used_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:device_codes, [:code_hash])

    # A signed-in app on a phone: a short-lived access token and a rotating
    # refresh token, both stored hashed.
    create table(:device_grants) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :platform, :string, null: false, default: "ios"
      add :access_token_hash, :binary, null: false
      add :access_expires_at, :utc_datetime, null: false
      add :refresh_token_hash, :binary, null: false
      add :previous_refresh_hash, :binary
      add :refresh_expires_at, :utc_datetime, null: false
      add :last_used_at, :utc_datetime
      add :ip, :string
      add :revoked_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:device_grants, [:user_id])
    create unique_index(:device_grants, [:access_token_hash])
    create unique_index(:device_grants, [:refresh_token_hash])
    create index(:device_grants, [:previous_refresh_hash])
  end
end
