defmodule ApertureWeb.ApiController do
  @moduledoc """
  Routes `/api/v1/*` requests to operations declared in
  `ApertureWeb.Api.Operations`, matching on HTTP method and path template.
  """
  use ApertureWeb, :controller

  alias ApertureWeb.Api.{Operations, Executor, OpenApi}

  def dispatch(conn, %{"path" => segments} = params) do
    method = conn.method |> String.downcase() |> String.to_existing_atom()

    case match(method, segments) do
      {:ok, op, path_params} ->
        raw = params |> Map.delete("path") |> Map.merge(path_params)

        meta = [via: "rest"] ++ Aperture.Audit.conn_info(conn)

        case Executor.run(op, conn.assigns.current_scope, raw, meta) do
          {:ok, status, data} -> conn |> put_status(status) |> json(data)
          {:error, status, error} -> conn |> put_status(status) |> json(%{error: error})
        end

      {:error, :method_not_allowed, allowed} ->
        conn
        |> put_resp_header("allow", allowed |> Enum.map_join(", ", &String.upcase(to_string(&1))))
        |> put_status(405)
        |> json(%{
          error: %{
            code: "method_not_allowed",
            message: "Use one of: #{Enum.map_join(allowed, ", ", &String.upcase(to_string(&1)))}"
          }
        })

      :error ->
        conn
        |> put_status(404)
        |> json(%{
          error: %{
            code: "unknown_endpoint",
            message: "No such endpoint. See /api/v1/openapi.json or /developers."
          }
        })
    end
  end

  def openapi(conn, _params), do: json(conn, OpenApi.spec())

  @doc false
  def match(method, segments) do
    candidates =
      Operations.all()
      |> Enum.map(fn op -> {op, match_path(op.path, segments)} end)
      |> Enum.filter(fn {_, m} -> m != :nomatch end)
      # Prefer templates with fewer :params, so /stories/archive beats /stories/:id.
      |> Enum.sort_by(fn {op, _} ->
        Enum.count(String.split(op.path, "/"), &String.starts_with?(&1, ":"))
      end)

    case Enum.find(candidates, fn {op, _} -> op.method == method end) do
      {op, {:ok, path_params}} ->
        {:ok, op, path_params}

      nil when candidates != [] ->
        {:error, :method_not_allowed,
         candidates |> Enum.map(fn {op, _} -> op.method end) |> Enum.uniq()}

      nil ->
        :error
    end
  end

  defp match_path(template, segments) do
    parts = String.split(template, "/", trim: true)

    if length(parts) == length(segments) do
      Enum.zip(parts, segments)
      |> Enum.reduce_while({:ok, %{}}, fn
        {":" <> name, value}, {:ok, acc} -> {:cont, {:ok, Map.put(acc, name, value)}}
        {same, same}, acc -> {:cont, acc}
        _, _ -> {:halt, :nomatch}
      end)
    else
      :nomatch
    end
  end
end
