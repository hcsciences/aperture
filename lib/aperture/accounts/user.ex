defmodule Aperture.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @account_types ~w(personal creator business agent)
  @reserved_usernames ~w(accounts api admin direct explore reels stories p reel create
    notifications saved developers mcp users media assets live dev settings about help
    login logout signup register search tags locations archive studio report favicon.ico llms.txt robots.txt)

  @derive {Jason.Encoder,
           only: [
             :id,
             :username,
             :name,
             :bio,
             :website,
             :pronouns,
             :account_type,
             :is_private,
             :is_verified,
             :followers_count,
             :following_count,
             :posts_count
           ]}

  schema "users" do
    field :email, :string
    field :username, :string
    field :name, :string
    field :bio, :string
    field :website, :string
    field :pronouns, :string
    field :avatar_path, :string
    field :account_type, :string, default: "personal"
    field :is_private, :boolean, default: false
    field :is_verified, :boolean, default: false
    field :hide_like_counts, :boolean, default: false
    field :followers_count, :integer, default: 0
    field :following_count, :integer, default: 0
    field :posts_count, :integer, default: 0
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true
    field :role, :string, default: "member"
    field :totp_secret, Aperture.Encrypted, redact: true
    field :totp_enabled_at, :utc_datetime
    field :totp_last_used_at, :utc_datetime
    field :suspended_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def account_types, do: @account_types

  @doc "Whether the user administers this server."
  def admin?(%__MODULE__{role: "admin"}), do: true
  def admin?(_), do: false

  @doc "Whether an admin has suspended the account."
  def suspended?(%__MODULE__{suspended_at: %DateTime{}}), do: true
  def suspended?(_), do: false

  @doc "Whether two-factor sign-in is on for this user (a code app or a passkey)."
  def two_factor?(%__MODULE__{totp_enabled_at: %DateTime{}}), do: true
  def two_factor?(%__MODULE__{} = user), do: Aperture.Accounts.has_passkeys?(user)

  @doc """
  A user changeset for registering a new account with username, email and password.
  """
  def registration_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email, :username, :name, :password, :account_type])
    |> validate_username(opts)
    |> validate_email(opts)
    |> validate_inclusion(:account_type, @account_types)
    |> validate_length(:name, max: 64)
    |> validate_password(opts)
  end

  @doc """
  A changeset for editing the public profile.
  """
  def profile_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [
      :username,
      :name,
      :bio,
      :website,
      :pronouns,
      :account_type,
      :is_private,
      :hide_like_counts
    ])
    |> validate_username(opts)
    |> validate_length(:name, max: 64)
    |> validate_length(:bio, max: 300)
    |> validate_length(:pronouns, max: 32)
    |> validate_length(:website, max: 200)
    |> validate_format(:website, ~r{^https?://[^\s]+$}, message: "must be a valid http(s) URL")
    |> validate_inclusion(:account_type, @account_types)
  end

  defp validate_username(changeset, opts) do
    changeset =
      changeset
      |> update_change(:username, &(&1 |> String.trim() |> String.trim_leading("@")))
      |> validate_required([:username])
      |> validate_length(:username, min: 2, max: 30)
      |> validate_format(:username, ~r/^[a-zA-Z0-9._]+$/,
        message: "may only contain letters, numbers, periods and underscores"
      )
      |> validate_format(:username, ~r/^(?!\.)(?!.*\.$)(?!.*\.\.)/,
        message: "cannot start or end with a period or contain consecutive periods"
      )
      |> validate_exclusion(:username, @reserved_usernames, message: "is reserved")

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:username, Aperture.Repo)
      |> unique_constraint(:username)
    else
      changeset
    end
  end

  @doc """
  A user changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
  """
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      |> validate_length(:email, max: 160)

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:email, Aperture.Repo)
      |> unique_constraint(:email)
      |> validate_email_changed()
    else
      changeset
    end
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  @doc """
  A user changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  def confirm_changeset(user) do
    now = DateTime.utc_now(:second)
    change(user, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no user or the user doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.
  """
  def valid_password?(%Aperture.Accounts.User{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end
end
