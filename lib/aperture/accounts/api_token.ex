defmodule Aperture.Accounts.ApiToken do
  @moduledoc """
  Long-lived bearer tokens for agents and scripts.

  Only a SHA-256 hash of the token is stored. The plaintext token is shown to the
  user exactly once, at creation time.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @prefix "apt_"

  # Each operation needs exactly one of these. Narrow tokens limit what a
  # misbehaving or manipulated agent can do.
  @scopes [
    {"content:read", "See feeds, posts, comments, stories, highlights, profiles and saved items"},
    {"content:write", "Post, edit, delete, comment, like, save and upload media"},
    {"social:write", "Follow, unfollow, block, mute and manage close friends and requests"},
    {"messages:read", "Read direct messages"},
    {"messages:write",
     "Send, react to and unsend direct messages, including shares and story replies"},
    {"account:write", "Change your profile, photo and privacy"},
    {"notifications:read", "Read notifications and mark them read"}
  ]
  @valid_scopes Enum.map(@scopes, &elem(&1, 0))
  @read_scopes ~w(content:read messages:read notifications:read)

  # Allowed lifetimes, in days. There is no "never".
  @lifetimes [7, 30, 90, 365]
  @default_lifetime 90

  schema "api_tokens" do
    field :name, :string
    field :token_hash, :binary, redact: true
    field :token_prefix, :string
    field :scopes, :string
    field :last_used_at, :utc_datetime
    field :expires_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :plaintext, :string, virtual: true, redact: true
    belongs_to :user, Aperture.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def valid_scopes, do: @valid_scopes
  def scope_descriptions, do: @scopes
  def read_scopes, do: @read_scopes
  def lifetimes, do: @lifetimes
  def default_lifetime, do: @default_lifetime

  @doc """
  Changeset for a new token. Takes `name`, `scopes` (a list or comma separated)
  and `expires_in_days` (one of #{inspect(@lifetimes)}, default #{@default_lifetime}).
  """
  def changeset(token, attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    attrs =
      case attrs["scopes"] do
        list when is_list(list) -> Map.put(attrs, "scopes", normalize_scopes(list))
        _ -> attrs
      end

    token
    |> cast(attrs, [:name, :scopes])
    |> update_change(:scopes, &normalize_scopes/1)
    |> put_expiry(attrs)
    |> validate_required([:name, :scopes, :expires_at])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_change(:scopes, fn :scopes, scopes ->
      parts = String.split(scopes, ",", trim: true)

      if parts != [] and Enum.all?(parts, &(&1 in @valid_scopes)),
        do: [],
        else: [scopes: "must be a comma separated list of: #{Enum.join(@valid_scopes, ", ")}"]
    end)
  end

  defp put_expiry(cs, attrs) do
    raw = attrs["expires_in_days"] || @default_lifetime

    days =
      case raw do
        n when is_integer(n) -> n
        s when is_binary(s) -> String.to_integer(s)
      end

    if days in @lifetimes do
      put_change(cs, :expires_at, DateTime.utc_now(:second) |> DateTime.add(days, :day))
    else
      add_error(cs, :expires_at, "must be one of #{Enum.join(@lifetimes, ", ")} days")
    end
  rescue
    ArgumentError -> add_error(cs, :expires_at, "must be a number of days")
  end

  @doc "Builds a new token struct with a random secret. Returns `{plaintext, struct}`."
  def build(user) do
    secret = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
    plaintext = @prefix <> secret

    {plaintext,
     %__MODULE__{
       user_id: user.id,
       token_hash: hash(plaintext),
       token_prefix: String.slice(plaintext, 0, 12),
       plaintext: plaintext
     }}
  end

  def hash(plaintext), do: :crypto.hash(:sha256, plaintext)

  def scope_list(%__MODULE__{scopes: scopes}), do: String.split(scopes || "", ",", trim: true)

  defp normalize_scopes(scopes) when is_list(scopes),
    do: scopes |> Enum.join(",") |> normalize_scopes()

  defp normalize_scopes(scopes) when is_binary(scopes) do
    scopes
    |> String.split([",", " "], trim: true)
    |> Enum.map(&String.downcase/1)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.join(",")
  end
end
