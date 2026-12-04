defmodule Aperture.Accounts.ApiToken do
  @moduledoc """
  Long-lived bearer tokens for agents and scripts.

  Only a SHA-256 hash of the token is stored. The plaintext token is shown to the
  user exactly once, at creation time.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @prefix "apt_"
  @valid_scopes ~w(read write)

  schema "api_tokens" do
    field :name, :string
    field :token_hash, :binary, redact: true
    field :token_prefix, :string
    field :scopes, :string, default: "read,write"
    field :last_used_at, :utc_datetime
    field :expires_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :plaintext, :string, virtual: true, redact: true
    belongs_to :user, Aperture.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def valid_scopes, do: @valid_scopes

  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :scopes, :expires_at])
    |> update_change(:scopes, &normalize_scopes/1)
    |> validate_required([:name, :scopes])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_change(:scopes, fn :scopes, scopes ->
      parts = String.split(scopes, ",", trim: true)

      if parts != [] and Enum.all?(parts, &(&1 in @valid_scopes)),
        do: [],
        else: [scopes: "must be a comma separated list of: read, write"]
    end)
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
