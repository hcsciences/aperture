defmodule ApertureWeb.DocsHTML do
  use ApertureWeb, :html

  alias ApertureWeb.Api.Operations

  def index(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="px-4 pt-6 pb-16 sm:px-0">
        <header class="max-w-2xl">
          <h1 class="text-3xl font-bold tracking-tight">Build with Aperture</h1>
          <p class="mt-3 text-lg text-muted">
            Everything a person can do here, an agent can do too: {@op_count} operations, served as a REST API and as MCP tools from the same definitions.
          </p>
        </header>

        <section class="mt-10 grid gap-4 md:grid-cols-3" aria-label="Ways to connect">
          <div class="rounded-xl bg-surface p-5 ring-1 ring-line">
            <h2 class="font-semibold">1. Get a token</h2>
            <p class="mt-1 text-sm text-muted">
              Create one in <.link
                navigate={~p"/accounts/api-tokens"}
                class="font-semibold text-action"
              >Settings › API and agents</.link>. Choose read-only or read and write.
            </p>
          </div>
          <div class="rounded-xl bg-surface p-5 ring-1 ring-line">
            <h2 class="font-semibold">2. Connect over MCP</h2>
            <p class="mt-1 text-sm text-muted">
              Streamable HTTP at <code class="font-mono text-ink">/mcp</code>. Works with Claude Code, Claude Desktop and any MCP client.
            </p>
          </div>
          <div class="rounded-xl bg-surface p-5 ring-1 ring-line">
            <h2 class="font-semibold">3. Or call REST</h2>
            <p class="mt-1 text-sm text-muted">
              JSON under <code class="font-mono text-ink">/api/v1</code>, described by <a
                href={~p"/api/v1/openapi.json"}
                class="font-semibold text-action"
              >OpenAPI 3.1</a>. Plain-text summary at <a
                href={~p"/llms.txt"}
                class="font-semibold text-action"
              >/llms.txt</a>.
            </p>
          </div>
        </section>

        <section class="mt-8 space-y-3">
          <h2 class="text-lg font-semibold">Quick start</h2>
          <pre
            class="overflow-x-auto rounded-xl bg-[#121317] p-4 font-mono text-[13px] leading-relaxed text-[#e8e9ee]"
            phx-no-curly-interpolation
          ><code># Add Aperture to Claude Code
    claude mcp add --transport http aperture <%= @base %>/mcp \
      --header "Authorization: Bearer apt_…"

    # Schedule a photo for next Friday, straight from a URL
    curl -X POST <%= @base %>/api/v1/posts \
      -H "Authorization: Bearer apt_…" -H "Content-Type: application/json" \
      -d '{"caption": "Golden hour", "display_at": "2026-12-11T17:30:00-05:00",
           "media": [{"url": "https://example.com/sunset.jpg", "alt_text": "Sunset over the bay"}]}'

    # Backdate a post to a summer day in 2019
    curl -X PATCH <%= @base %>/api/v1/posts/42/date \
      -H "Authorization: Bearer apt_…" -H "Content-Type: application/json" \
      -d '{"display_at": "2019-07-04"}'</code></pre>
          <p class="max-w-2xl text-sm text-muted">
            The display date is the one thing Aperture adds to the familiar model. A past date puts content back in time on your profile and in feeds; a future date keeps it private to you until that moment, then publishes it and sends notifications.
          </p>
        </section>

        <section class="mt-12" aria-label="Operations">
          <h2 class="text-lg font-semibold">Operations</h2>
          <p class="mt-1 text-sm text-muted">
            Each operation is an MCP tool with the same name, and a REST endpoint.
          </p>
          <nav class="no-scrollbar mt-4 flex gap-2 overflow-x-auto pb-1" aria-label="Operation groups">
            <a
              :for={{group, _} <- @groups}
              href={"#group-#{slug(group)}"}
              class="shrink-0 rounded-full px-3 py-1 text-sm font-semibold ring-1 ring-line hover:bg-sunken"
            >{group}</a>
          </nav>

          <div :for={{group, ops} <- @groups} id={"group-#{slug(group)}"} class="mt-8 scroll-mt-20">
            <h3 class="mb-3 text-base font-semibold">{group}</h3>
            <div class="divide-y divide-line overflow-hidden rounded-xl bg-surface ring-1 ring-line">
              <details :for={op <- ops} id={"op-#{op.name}"} class="group">
                <summary class="flex cursor-pointer list-none items-center gap-3 px-4 py-3 hover:bg-sunken">
                  <span class={[
                    "w-14 shrink-0 rounded px-1.5 py-0.5 text-center font-mono text-[11px] font-bold",
                    method_class(op.method)
                  ]}>{op.method |> to_string() |> String.upcase()}</span>
                  <code class="min-w-0 flex-1 truncate font-mono text-sm">/api/v1{op.path}</code>
                  <code class="hidden font-mono text-xs text-muted sm:block">{op.name}</code>
                  <span
                    :if={op.scope == :write}
                    class="rounded-full bg-sunken px-2 py-0.5 text-[11px] font-semibold text-muted"
                  >write</span>
                  <.icon
                    name="hero-chevron-down-mini"
                    class="size-4 text-muted transition-transform group-open:rotate-180"
                  />
                </summary>
                <div class="border-t border-line px-4 py-4 text-sm">
                  <p class="font-semibold">{op.title}</p>
                  <p class="mt-1 text-muted">{op.description}</p>
                  <% schema = Operations.input_schema(op) %>
                  <table :if={schema.properties != %{}} class="mt-3 w-full text-left text-[13px]">
                    <thead class="text-xs text-muted">
                      <tr>
                        <th class="py-1 pr-4 font-semibold">Parameter</th><th class="py-1 pr-4 font-semibold">
                          Type
                        </th><th class="py-1 font-semibold">Description</th>
                      </tr>
                    </thead>
                    <tbody class="divide-y divide-line">
                      <tr
                        :for={{name, prop} <- Enum.sort_by(schema.properties, &elem(&1, 0))}
                        class="align-top"
                      >
                        <td class="py-1.5 pr-4 font-mono whitespace-nowrap">
                          {name}<span
                            :if={to_string(name) in Enum.map(op.required, &to_string/1)}
                            class="text-heart"
                          >*</span>
                        </td>
                        <td class="py-1.5 pr-4 font-mono whitespace-nowrap text-muted">
                          {type_label(prop)}
                        </td>
                        <td class="py-1.5 text-muted">{prop[:description]}</td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </details>
            </div>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp slug(group), do: group |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-")

  defp method_class(:get), do: "bg-ok/15 text-ok"
  defp method_class(:delete), do: "bg-heart/15 text-heart"
  defp method_class(_), do: "bg-action/15 text-action"

  defp type_label(%{type: "array", items: %{type: t}}), do: "#{t}[]"
  defp type_label(%{type: "array"}), do: "array"
  defp type_label(%{enum: values}), do: Enum.join(values, " | ")
  defp type_label(%{type: t}), do: to_string(t)
  defp type_label(_), do: "any"
end
