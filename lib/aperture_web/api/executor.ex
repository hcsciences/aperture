defmodule ApertureWeb.Api.Executor do
  @moduledoc """
  Runs an operation for an authenticated scope and normalizes the outcome into
  `{:ok, http_status, body}` or `{:error, http_status, error_body}`. Shared by
  the REST API and the MCP server so both behave identically.
  """
  require Logger

  alias ApertureWeb.Api.Operations
  alias ApertureWeb.Api.Operations.Op
  alias Aperture.Accounts.Scope

  @doc """
  Runs `op`. `meta` carries request details for the activity log: `:via`
  ("rest" or "mcp"), `:ip` and `:user_agent`. Every call made with an API token
  is logged, whatever its outcome.
  """
  def run(%Op{} = op, %Scope{} = scope, raw_params, meta \\ []) do
    result = do_run(op, scope, raw_params)
    log_call(op, scope, raw_params, result, meta)
    result
  end

  defp log_call(op, %Scope{api_token: %{id: token_id}, user: user}, params, result, meta) do
    {outcome, status} =
      case result do
        {:ok, status, _} -> {"ok", status}
        {:error, status, %{code: code}} -> {code, status}
        {:error, status, _} -> {"error", status}
      end

    target_id =
      case params["id"] do
        id when is_integer(id) -> id
        id when is_binary(id) -> with({n, ""} <- Integer.parse(id), do: n, else: (_ -> nil))
        _ -> nil
      end

    Aperture.Audit.log(user, "agent", op.name,
      api_token_id: token_id,
      outcome: outcome,
      target_id: target_id,
      ip: meta[:ip],
      user_agent: meta[:user_agent],
      metadata: %{via: meta[:via] || "rest", status: status, scope: op.scope}
    )
  end

  defp log_call(_op, _scope, _params, _result, _meta), do: :ok

  defp do_run(op, scope, raw_params) do
    with :ok <- authorize(op, scope),
         {:ok, params} <- Operations.cast_params(op, raw_params) do
      ctx = %{user: scope.user, scope: scope}

      try do
        case op.handler.(ctx, params) do
          {:ok, data} -> {:ok, 200, data}
          {:created, data} -> {:ok, 201, data}
          {:error, reason} -> error(reason)
          other -> error({:unexpected, other})
        end
      rescue
        e in [Ecto.NoResultsError, Ecto.Query.CastError] ->
          _ = e
          error(:not_found)

        e ->
          Logger.error(
            "Operation #{op.name} crashed: " <> Exception.format(:error, e, __STACKTRACE__)
          )

          {:error, 500,
           %{code: "internal_error", message: "Something went wrong while running #{op.name}."}}
      end
    else
      {:error, reason} -> error(reason)
    end
  end

  defp authorize(%Op{scope: needed}, scope) do
    if Scope.allows?(scope, needed),
      do: :ok,
      else: {:error, {:insufficient_scope, needed}}
  end

  @doc false
  def error(:not_found),
    do: {:error, 404, %{code: "not_found", message: "Not found, or you don't have access to it."}}

  def error(:forbidden), do: {:error, 403, %{code: "forbidden", message: "You can't do that."}}

  def error(:recent_sign_in_required),
    do:
      {:error, 403,
       %{
         code: "recent_sign_in_required",
         message: "For your security, sign in again before doing this."
       }}

  def error(:blocked),
    do:
      {:error, 403,
       %{code: "blocked", message: "This action isn't available because of a block."}}

  def error({:insufficient_scope, needed}),
    do:
      {:error, 403,
       %{code: "insufficient_scope", message: "This token lacks the \"#{needed}\" scope."}}

  def error({:invalid_params, errors}),
    do:
      {:error, 400,
       %{
         code: "invalid_params",
         message: "Some parameters are missing or invalid.",
         details: errors
       }}

  def error(%Ecto.Changeset{} = cs) do
    details =
      Ecto.Changeset.traverse_errors(cs, fn {msg, opts} ->
        Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
          opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
        end)
      end)

    summary =
      details |> Enum.map_join("; ", fn {k, v} -> "#{k} #{Enum.join(List.wrap(v), ", ")}" end)

    {:error, 422, %{code: "validation_failed", message: summary, details: details}}
  end

  def error(:media_not_found),
    do:
      {:error, 422,
       %{
         code: "media_not_found",
         message:
           "One or more media_ids were not found, belong to someone else, or are already attached."
       }}

  def error(message) when is_binary(message),
    do: {:error, 422, %{code: "unprocessable", message: message}}

  def error(atom) when is_atom(atom) do
    {:error, 400,
     %{
       code: Atom.to_string(atom),
       message: atom |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()
     }}
  end

  def error(other) do
    Logger.warning("Unexpected operation result: #{inspect(other)}")
    {:error, 500, %{code: "internal_error", message: "Unexpected result."}}
  end
end
