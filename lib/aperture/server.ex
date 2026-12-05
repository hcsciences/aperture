defmodule Aperture.Server do
  @moduledoc """
  Server-wide settings and first-run setup.

    * `signup_mode`: `"invite"` (the default: new accounts need an invite link),
      `"open"` (anyone who can reach the server can sign up) or `"closed"`.
    * `public_viewing`: whether people who aren't signed in can see public
      accounts. Off by default, so a server shows nothing to strangers.
    * `require_two_factor`: whether every account must turn on two-factor.

  A brand-new server has no accounts. The first one becomes the admin, and to
  stop a stranger from claiming it, creating it needs the one-time setup code
  printed in the server log at startup.
  """
  import Ecto.Query
  require Logger

  alias Aperture.Repo
  alias Aperture.Server.Settings

  @cache_key {__MODULE__, :settings}
  @setup_key {__MODULE__, :setup_code}

  @doc "The current settings (cached)."
  def settings do
    case :persistent_term.get(@cache_key, nil) do
      nil -> reload()
      s -> s
    end
  end

  defp reload do
    s = Repo.get(Settings, 1) || Repo.insert!(%Settings{id: 1})
    :persistent_term.put(@cache_key, s)
    s
  end

  @doc "Clears the cache (tests and admin updates)."
  def clear_cache, do: :persistent_term.erase(@cache_key)

  def signup_mode, do: settings().signup_mode
  def public_viewing?, do: settings().public_viewing
  def require_two_factor?, do: settings().require_two_factor

  def change_settings(attrs \\ %{}), do: Settings.changeset(settings(), attrs)

  @doc "Updates the settings. Only call this for an admin."
  def update_settings(attrs) do
    result = settings() |> Settings.changeset(attrs) |> Repo.update()
    clear_cache()
    result
  end

  ## First-run setup

  @doc "Whether the server has no accounts yet."
  def needs_setup?, do: not Repo.exists?(from(u in Aperture.Accounts.User, select: 1))

  @doc "The one-time code needed to create the first account."
  def setup_code do
    case :persistent_term.get(@setup_key, nil) do
      nil ->
        code =
          :crypto.strong_rand_bytes(6)
          |> Base.encode32(padding: false)
          |> String.replace(~r/(.{5})(?=.)/, "\\1-")

        :persistent_term.put(@setup_key, code)
        code

      code ->
        code
    end
  end

  @doc "Checks a setup code in constant time."
  def valid_setup_code?(code) when is_binary(code) do
    normalize = fn c -> c |> String.upcase() |> String.replace(~r/[^A-Z0-9]/, "") end
    Plug.Crypto.secure_compare(normalize.(code), normalize.(setup_code()))
  end

  def valid_setup_code?(_), do: false

  @doc "Logs the setup code if the server has no accounts. Called at startup."
  def announce_setup do
    if needs_setup?() do
      Logger.warning("""

      ┌──────────────────────────────────────────────────────────────┐
        Aperture has no accounts yet.
        Create the first one (it becomes the admin) at /accounts/signup
        with this setup code: #{setup_code()}
      └──────────────────────────────────────────────────────────────┘
      """)
    end

    :ok
  rescue
    _ -> :ok
  end
end
