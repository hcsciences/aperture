defmodule ApertureWeb.Api.OpenApi do
  @moduledoc "Builds an OpenAPI 3.1 document from the operation registry."

  alias ApertureWeb.Api.Operations

  def spec do
    paths =
      Operations.all()
      |> Enum.group_by(&openapi_path(&1.path))
      |> Map.new(fn {path, ops} ->
        {path, Map.new(ops, &{to_string(&1.method), operation(&1)})}
      end)

    %{
      openapi: "3.1.0",
      info: %{
        title: "Aperture API",
        version: ApertureWeb.Api.Guide.version(),
        description: ApertureWeb.Api.Guide.instructions()
      },
      servers: [%{url: ApertureWeb.Endpoint.url() <> "/api/v1"}],
      security: [%{bearer: []}],
      components: %{
        securitySchemes: %{
          bearer: %{
            type: "http",
            scheme: "bearer",
            description: "API token from /accounts/api-tokens"
          }
        },
        schemas: %{
          Error: %{
            type: "object",
            properties: %{
              error: %{
                type: "object",
                properties: %{
                  code: %{type: "string"},
                  message: %{type: "string"},
                  details: %{type: "object"}
                }
              }
            }
          }
        }
      },
      paths: paths
    }
  end

  defp openapi_path(path),
    do: "/" <> (path |> String.split("/", trim: true) |> Enum.map_join("/", &templ/1))

  defp templ(":" <> name), do: "{#{name}}"
  defp templ(seg), do: seg

  defp operation(op) do
    path_params =
      op.path
      |> String.split("/")
      |> Enum.filter(&String.starts_with?(&1, ":"))
      |> Enum.map(&String.trim_leading(&1, ":"))

    body_or_query = Map.drop(op.params, Enum.map(path_params, &String.to_existing_atom/1))

    base = %{
      operationId: op.name,
      summary: op.title,
      description: op.description,
      tags: [op.group],
      "x-required-scope": op.scope,
      parameters:
        Enum.map(path_params, fn name ->
          %{
            name: name,
            in: "path",
            required: true,
            schema: Map.take(op.params[String.to_existing_atom(name)], [:type])
          }
        end),
      responses: %{
        "200" => %{description: "Success"},
        "400" => %{
          description: "Invalid parameters",
          content: %{"application/json" => %{schema: %{"$ref" => "#/components/schemas/Error"}}}
        },
        "401" => %{description: "Missing or invalid token"},
        "404" => %{description: "Not found"},
        "422" => %{
          description: "Validation failed",
          content: %{"application/json" => %{schema: %{"$ref" => "#/components/schemas/Error"}}}
        }
      }
    }

    required = op.required -- path_params

    cond do
      body_or_query == %{} ->
        base

      op.method in [:get, :delete] ->
        query =
          Enum.map(body_or_query, fn {name, schema} ->
            %{
              name: to_string(name),
              in: "query",
              required: to_string(name) in required,
              schema: schema,
              description: schema[:description]
            }
          end)

        %{base | parameters: base.parameters ++ query}

      true ->
        schema = %{type: "object", properties: body_or_query, required: required}

        content =
          %{"application/json" => %{schema: schema}}
          |> then(fn c ->
            if op.name in ["upload_media", "set_avatar", "set_video_cover", "create_post"],
              do:
                Map.put(c, "multipart/form-data", %{
                  schema:
                    put_in(schema, [:properties, :file], %{type: "string", format: "binary"})
                }),
              else: c
          end)

        Map.put(base, :requestBody, %{required: required != [], content: content})
    end
  end
end
