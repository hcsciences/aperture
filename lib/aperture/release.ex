defmodule Aperture.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :aperture

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  Fills an empty database with the demo accounts and posts
  (`priv/repo/seeds.exs`) and closes sign-ups. The public demo server runs it
  after each reset; see `deploy/fly`. Run it with `PHX_SERVER` unset, so the
  app starts without serving.
  """
  def seed_demo do
    load_app()
    {:ok, _} = Application.ensure_all_started(@app)
    Code.eval_file(Application.app_dir(@app, "priv/repo/seeds.exs"))
    {:ok, _} = Aperture.Server.update_settings(%{"signup_mode" => "closed"})
    :ok
  end

  @demo_accounts ~w(maya theo.lens nova_agent juniper river.cafe kai)

  @doc """
  Whether every demo account is still there. A reviewer trying "Delete account"
  really deletes one; the demo server reseeds when this turns false, so the
  next person can still sign in.
  """
  def demo_intact? do
    load_app()

    {:ok, intact, _} =
      Ecto.Migrator.with_repo(Aperture.Repo, fn repo ->
        import Ecto.Query

        count =
          repo.aggregate(
            from(u in Aperture.Accounts.User,
              where: u.username in ^@demo_accounts and is_nil(u.suspended_at)
            ),
            :count
          )

        count == length(@demo_accounts)
      end)

    intact
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
