defmodule Aperture.Server.Settings do
  @moduledoc "Server-wide settings, stored as a single row."
  use Ecto.Schema
  import Ecto.Changeset

  @signup_modes ~w(invite open closed)

  schema "server_settings" do
    field :signup_mode, :string, default: "invite"
    field :public_viewing, :boolean, default: false
    field :require_two_factor, :boolean, default: false
    timestamps(type: :utc_datetime)
  end

  def signup_modes, do: @signup_modes

  def changeset(settings, attrs) do
    settings
    |> cast(attrs, [:signup_mode, :public_viewing, :require_two_factor])
    |> validate_inclusion(:signup_mode, @signup_modes)
  end
end
