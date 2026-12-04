defmodule Aperture.Repo.Migrations.CreateUsersAuthTables do
  use Ecto.Migration

  def change do
    create table(:users) do
      add :email, :string, null: false, collation: :nocase
      add :username, :string, null: false, collation: :nocase
      add :name, :string
      add :bio, :text
      add :website, :string
      add :pronouns, :string
      add :avatar_path, :string
      add :account_type, :string, null: false, default: "personal"
      add :is_private, :boolean, null: false, default: false
      add :is_verified, :boolean, null: false, default: false
      add :hide_like_counts, :boolean, null: false, default: false
      add :followers_count, :integer, null: false, default: 0
      add :following_count, :integer, null: false, default: 0
      add :posts_count, :integer, null: false, default: 0
      add :hashed_password, :string
      add :confirmed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:email])
    create unique_index(:users, [:username])

    create table(:users_tokens) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token, :binary, null: false, size: 32
      add :context, :string, null: false
      add :sent_to, :string
      add :authenticated_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:users_tokens, [:user_id])
    create unique_index(:users_tokens, [:context, :token])
  end
end
