defmodule Aperture.Encrypted do
  @moduledoc """
  An Ecto type that encrypts a binary at rest (AES-256-GCM via
  `Plug.Crypto.MessageEncryptor`), with a key derived from the endpoint's
  `secret_key_base`. Used for two-factor secrets, so a copy of the database
  alone isn't enough to generate someone's codes.
  """
  use Ecto.Type

  @salt "aperture encrypted field v1"

  def type, do: :binary

  def cast(nil), do: {:ok, nil}
  def cast(value) when is_binary(value), do: {:ok, value}
  def cast(_), do: :error

  def dump(nil), do: {:ok, nil}

  def dump(value) when is_binary(value) do
    {secret, sign} = keys()
    {:ok, Plug.Crypto.MessageEncryptor.encrypt(value, secret, sign)}
  end

  def dump(_), do: :error

  def load(nil), do: {:ok, nil}

  def load(ciphertext) when is_binary(ciphertext) do
    {secret, sign} = keys()

    case Plug.Crypto.MessageEncryptor.decrypt(ciphertext, secret, sign) do
      {:ok, value} -> {:ok, value}
      :error -> :error
    end
  end

  defp keys do
    base = ApertureWeb.Endpoint.config(:secret_key_base)

    {Plug.Crypto.KeyGenerator.generate(base, @salt <> " encrypt", length: 32),
     Plug.Crypto.KeyGenerator.generate(base, @salt <> " sign", length: 32)}
  end
end
