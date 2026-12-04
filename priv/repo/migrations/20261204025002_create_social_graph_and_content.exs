defmodule Aperture.Repo.Migrations.CreateSocialGraphAndContent do
  use Ecto.Migration

  def change do
    # ── API tokens for agents ────────────────────────────────────────────
    create table(:api_tokens) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :token_hash, :binary, null: false
      add :token_prefix, :string, null: false
      add :scopes, :string, null: false, default: "read,write"
      add :last_used_at, :utc_datetime
      add :expires_at, :utc_datetime
      add :revoked_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:api_tokens, [:token_hash])
    create index(:api_tokens, [:user_id])

    # ── Social graph ─────────────────────────────────────────────────────
    create table(:follows) do
      add :follower_id, references(:users, on_delete: :delete_all), null: false
      add :followee_id, references(:users, on_delete: :delete_all), null: false
      add :status, :string, null: false, default: "accepted"
      add :favorite, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:follows, [:follower_id, :followee_id])
    create index(:follows, [:followee_id, :status])

    create table(:blocks) do
      add :blocker_id, references(:users, on_delete: :delete_all), null: false
      add :blocked_id, references(:users, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:blocks, [:blocker_id, :blocked_id])
    create index(:blocks, [:blocked_id])

    create table(:mutes) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :muted_id, references(:users, on_delete: :delete_all), null: false
      add :mute_posts, :boolean, null: false, default: true
      add :mute_stories, :boolean, null: false, default: true
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:mutes, [:user_id, :muted_id])

    create table(:close_friends) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :friend_id, references(:users, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:close_friends, [:user_id, :friend_id])

    # ── Posts & media ────────────────────────────────────────────────────
    create table(:posts) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      # photo | carousel | reel
      add :kind, :string, null: false
      add :caption, :text
      add :location, :string
      add :audio_name, :string
      # published | draft | archived
      add :status, :string, null: false, default: "published"
      # The creator-chosen date the post shows as. Future = scheduled, past = backdated.
      add :display_at, :utc_datetime_usec, null: false
      add :comments_disabled, :boolean, null: false, default: false
      add :hide_like_count, :boolean, null: false, default: false
      add :pinned_at, :utc_datetime_usec
      add :edited_at, :utc_datetime_usec
      # When mention/tag notifications went out (deferred until display_at for scheduled posts)
      add :notified_at, :utc_datetime_usec
      add :likes_count, :integer, null: false, default: 0
      add :comments_count, :integer, null: false, default: 0
      add :saves_count, :integer, null: false, default: 0
      add :views_count, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec)
    end

    create index(:posts, [:user_id, :status, :display_at])
    create index(:posts, [:status, :display_at])
    create index(:posts, [:kind, :status, :display_at])
    create index(:posts, [:location])
    create index(:posts, [:notified_at, :display_at])

    create table(:stories) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :caption, :string
      add :link_url, :string
      # everyone | close_friends
      add :audience, :string, null: false, default: "everyone"
      add :display_at, :utc_datetime_usec, null: false
      add :expires_at, :utc_datetime_usec, null: false
      add :views_count, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec)
    end

    create index(:stories, [:user_id, :display_at])
    create index(:stories, [:expires_at])

    create table(:media) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :post_id, references(:posts, on_delete: :delete_all)
      add :story_id, references(:stories, on_delete: :delete_all)
      add :position, :integer, null: false, default: 0
      # image | video
      add :kind, :string, null: false
      add :content_type, :string, null: false
      add :path, :string, null: false
      add :display_path, :string
      add :thumb_path, :string
      add :poster_path, :string
      add :width, :integer
      add :height, :integer
      add :duration_ms, :integer
      add :byte_size, :integer
      add :alt_text, :text
      add :checksum, :string
      timestamps(type: :utc_datetime_usec)
    end

    create index(:media, [:post_id, :position])
    create index(:media, [:story_id])
    create index(:media, [:user_id])

    create table(:post_tags) do
      add :post_id, references(:posts, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :media_id, references(:media, on_delete: :delete_all)
      add :x, :float
      add :y, :float
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:post_tags, [:post_id, :user_id])
    create index(:post_tags, [:user_id])

    create table(:hashtags) do
      add :name, :string, null: false, collation: :nocase
      add :posts_count, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:hashtags, [:name])

    create table(:post_hashtags, primary_key: false) do
      add :post_id, references(:posts, on_delete: :delete_all), null: false, primary_key: true

      add :hashtag_id, references(:hashtags, on_delete: :delete_all),
        null: false,
        primary_key: true
    end

    create index(:post_hashtags, [:hashtag_id])

    create table(:likes) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :post_id, references(:posts, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:likes, [:post_id, :user_id])
    create index(:likes, [:user_id])

    create table(:comments) do
      add :post_id, references(:posts, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :parent_id, references(:comments, on_delete: :delete_all)
      add :body, :text, null: false
      add :likes_count, :integer, null: false, default: 0
      add :replies_count, :integer, null: false, default: 0
      add :pinned_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create index(:comments, [:post_id, :parent_id, :inserted_at])
    create index(:comments, [:user_id])

    create table(:comment_likes) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :comment_id, references(:comments, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:comment_likes, [:comment_id, :user_id])

    create table(:collections) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:collections, [:user_id, :name])

    create table(:saves) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :post_id, references(:posts, on_delete: :delete_all), null: false
      add :collection_id, references(:collections, on_delete: :nilify_all)
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:saves, [:user_id, :post_id])
    create index(:saves, [:collection_id])

    # ── Stories: views & highlights ──────────────────────────────────────
    create table(:story_views) do
      add :story_id, references(:stories, on_delete: :delete_all), null: false
      add :viewer_id, references(:users, on_delete: :delete_all), null: false
      add :reaction, :string
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:story_views, [:story_id, :viewer_id])

    create table(:highlights) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :title, :string, null: false
      add :cover_media_id, references(:media, on_delete: :nilify_all)
      add :position, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec)
    end

    create index(:highlights, [:user_id, :position])

    create table(:highlight_items) do
      add :highlight_id, references(:highlights, on_delete: :delete_all), null: false
      add :story_id, references(:stories, on_delete: :delete_all), null: false
      add :position, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:highlight_items, [:highlight_id, :story_id])

    # ── Direct messages ──────────────────────────────────────────────────
    create table(:conversations) do
      add :title, :string
      add :is_group, :boolean, null: false, default: false
      add :last_message_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create index(:conversations, [:last_message_at])

    create table(:conversation_members) do
      add :conversation_id, references(:conversations, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :last_read_at, :utc_datetime_usec
      add :muted, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:conversation_members, [:conversation_id, :user_id])
    create index(:conversation_members, [:user_id])

    create table(:messages) do
      add :conversation_id, references(:conversations, on_delete: :delete_all), null: false
      add :sender_id, references(:users, on_delete: :delete_all), null: false
      add :body, :text
      add :shared_post_id, references(:posts, on_delete: :nilify_all)
      add :story_id, references(:stories, on_delete: :nilify_all)
      add :media_id, references(:media, on_delete: :nilify_all)
      timestamps(type: :utc_datetime_usec)
    end

    create index(:messages, [:conversation_id, :inserted_at])

    create table(:message_reactions) do
      add :message_id, references(:messages, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :emoji, :string, null: false, default: "❤️"
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:message_reactions, [:message_id, :user_id])

    # ── Notifications ────────────────────────────────────────────────────
    create table(:notifications) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :actor_id, references(:users, on_delete: :delete_all), null: false
      add :type, :string, null: false
      add :post_id, references(:posts, on_delete: :delete_all)
      add :comment_id, references(:comments, on_delete: :delete_all)
      add :story_id, references(:stories, on_delete: :delete_all)
      add :read_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:notifications, [:user_id, :inserted_at])
    create index(:notifications, [:user_id, :read_at])
  end
end
