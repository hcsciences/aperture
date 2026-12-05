defmodule Aperture.Audit do
  @moduledoc """
  The activity log. Two kinds of entries:

    * `"security"`: sign-ins (and failed attempts), password and two-factor
      changes, signed-in devices, tokens created and revoked, admin actions.
    * `"agent"`: every operation an API token ran, with its outcome.

  Entries are kept for #{90} days.
  """
  import Ecto.Query

  alias Aperture.Repo
  alias Aperture.Audit.Event
  alias Aperture.Accounts.User

  @retention_days 90

  @doc """
  Records an event for `user`. Options: `:api_token_id`, `:outcome`,
  `:target_type`, `:target_id`, `:ip`, `:user_agent`, `:metadata`.

  Logging never fails the caller: errors are swallowed and logged.
  """
  def log(user_or_id, category, action, opts \\ [])

  def log(%User{id: id}, category, action, opts), do: log(id, category, action, opts)

  def log(user_id, category, action, opts) when is_integer(user_id) do
    %Event{
      user_id: user_id,
      category: category,
      action: to_string(action),
      outcome: to_string(opts[:outcome] || "ok"),
      api_token_id: opts[:api_token_id],
      target_type: opts[:target_type] && to_string(opts[:target_type]),
      target_id: opts[:target_id],
      ip: opts[:ip],
      user_agent: opts[:user_agent] && String.slice(opts[:user_agent], 0, 255),
      metadata: Map.new(opts[:metadata] || %{})
    }
    |> Repo.insert()
    |> case do
      {:ok, event} ->
        event

      {:error, reason} ->
        require Logger
        Logger.error("audit log insert failed: #{inspect(reason)}")
        nil
    end
  end

  def log(nil, _category, _action, _opts), do: nil

  @doc "Shortcut for security events."
  def security(user, action, opts \\ []), do: log(user, "security", action, opts)

  @doc "Recent security events for `user`, newest first."
  def list_security(%User{id: uid}, limit \\ 50) do
    from(e in Event,
      where: e.user_id == ^uid and e.category == "security",
      order_by: [desc: e.inserted_at, desc: e.id],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc "Recent actions taken with one of `user`'s tokens, newest first."
  def list_for_token(%User{id: uid}, token_id, limit \\ 50) do
    from(e in Event,
      where: e.user_id == ^uid and e.api_token_id == ^token_id,
      order_by: [desc: e.inserted_at, desc: e.id],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc "Deletes entries older than the retention period."
  def prune do
    cutoff = DateTime.utc_now() |> DateTime.add(-@retention_days, :day)
    {n, _} = from(e in Event, where: e.inserted_at < ^cutoff) |> Repo.delete_all()
    n
  end

  @doc "Connection details worth recording: IP and user agent."
  def conn_info(%Plug.Conn{} = conn) do
    [
      ip: conn.remote_ip |> :inet.ntoa() |> to_string(),
      user_agent: conn |> Plug.Conn.get_req_header("user-agent") |> List.first()
    ]
  end

  def conn_info(_), do: []
end
