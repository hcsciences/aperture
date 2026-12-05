defmodule Aperture.Repo.Migrations.AddSecurityFoundation do
  use Ecto.Migration

  def up do
    # Server-wide settings: a single row.
    create table(:server_settings) do
      add :signup_mode, :string, null: false, default: "invite"
      add :public_viewing, :boolean, null: false, default: false
      add :require_two_factor, :boolean, null: false, default: false
      timestamps(type: :utc_datetime)
    end

    execute """
    INSERT INTO server_settings (id, signup_mode, public_viewing, require_two_factor, inserted_at, updated_at)
    VALUES (1, 'invite', 0, 0, datetime('now'), datetime('now'))
    """

    alter table(:users) do
      add :role, :string, null: false, default: "member"
      add :totp_secret, :binary
      add :totp_enabled_at, :utc_datetime
      add :totp_last_used_at, :utc_datetime
    end

    # The oldest account on an existing server becomes its admin.
    execute "UPDATE users SET role = 'admin' WHERE id = (SELECT min(id) FROM users)"

    create table(:invites) do
      add :token_hash, :binary, null: false
      add :created_by_id, references(:users, on_delete: :delete_all), null: false
      add :used_by_id, references(:users, on_delete: :nilify_all)
      add :note, :string
      add :expires_at, :utc_datetime, null: false
      add :used_at, :utc_datetime
      add :revoked_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:invites, [:token_hash])

    create table(:recovery_codes) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :code_hash, :binary, null: false
      add :used_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:recovery_codes, [:user_id])

    create table(:passkeys) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :credential_id, :binary, null: false
      add :public_key, :binary, null: false
      add :sign_count, :integer, null: false, default: 0
      add :aaguid, :binary
      add :last_used_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:passkeys, [:user_id])
    create unique_index(:passkeys, [:credential_id])

    create table(:audit_events) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :api_token_id, references(:api_tokens, on_delete: :nilify_all)
      add :category, :string, null: false
      add :action, :string, null: false
      add :outcome, :string, null: false, default: "ok"
      add :target_type, :string
      add :target_id, :integer
      add :ip, :string
      add :user_agent, :string
      add :metadata, :map, null: false, default: %{}
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:audit_events, [:user_id, :inserted_at])
    create index(:audit_events, [:api_token_id, :inserted_at])

    # Signed-in devices: what browser, from where, last seen.
    alter table(:users_tokens) do
      add :user_agent, :string
      add :ip, :string
      add :last_seen_at, :utc_datetime
    end

    # Session tokens were stored as issued; they are hashed from now on, so
    # everyone signs in again once.
    execute "DELETE FROM users_tokens WHERE context = 'session'"

    # Every agent token now expires. Existing ones get 90 days.
    execute """
    UPDATE api_tokens SET expires_at = datetime('now', '+90 days')
    WHERE expires_at IS NULL AND revoked_at IS NULL
    """

    # The old read/write scopes become the narrower scopes they covered.
    execute """
    UPDATE api_tokens SET scopes = CASE scopes
      WHEN 'read' THEN 'content:read,messages:read,notifications:read'
      WHEN 'write' THEN 'account:write,content:write,messages:write,notifications:read,social:write'
      ELSE 'account:write,content:read,content:write,messages:read,messages:write,notifications:read,social:write'
    END
    """

    # A highlight cover must be one of the highlight's own stories; any other
    # cover (a message photo, a draft) is cleared and falls back to the first
    # story the viewer can see.
    execute """
    UPDATE highlights SET cover_media_id = NULL
    WHERE cover_media_id IS NOT NULL AND cover_media_id NOT IN (
      SELECT m.id FROM media m
      JOIN highlight_items i ON i.story_id = m.story_id
      WHERE i.highlight_id = highlights.id
    )
    """

    # Media permission checks look files up by stored path.
    create index(:media, [:path])
    create index(:media, [:display_path])
    create index(:media, [:thumb_path])
    create index(:media, [:poster_path])
    create index(:users, [:avatar_path])
  end

  def down do
    drop index(:users, [:avatar_path])
    drop index(:media, [:poster_path])
    drop index(:media, [:thumb_path])
    drop index(:media, [:display_path])
    drop index(:media, [:path])

    alter table(:users_tokens) do
      remove :user_agent
      remove :ip
      remove :last_seen_at
    end

    drop table(:audit_events)
    drop table(:passkeys)
    drop table(:recovery_codes)
    drop table(:invites)

    alter table(:users) do
      remove :role
      remove :totp_secret
      remove :totp_enabled_at
      remove :totp_last_used_at
    end

    drop table(:server_settings)
  end
end
