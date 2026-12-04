defmodule Aperture.Repo do
  use Ecto.Repo,
    otp_app: :aperture,
    adapter: Ecto.Adapters.SQLite3
end
