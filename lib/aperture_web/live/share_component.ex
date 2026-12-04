defmodule ApertureWeb.Live.ShareComponent do
  @moduledoc "The share sheet: send a post to people by direct message, or copy its link."
  use ApertureWeb, :live_component

  alias Aperture.{Accounts, Messaging, Social}

  @impl true
  def mount(socket), do: {:ok, assign(socket, query: "", selected: [], results: [], note: "")}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if socket.assigns.results == [] and socket.assigns.query == "",
        do: assign(socket, :results, default_people(assigns.current_user)),
        else: socket

    {:ok, socket}
  end

  defp default_people(user) do
    recent =
      user
      |> Messaging.list_conversations(limit: 8)
      |> Enum.flat_map(&Messaging.other_users(&1.conversation, user))

    (recent ++ Social.list_following(user, limit: 12)) |> Enum.uniq_by(& &1.id) |> Enum.take(12)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <.modal id="share-modal" show title="Share" on_cancel={JS.push("close", target: @myself)}>
        <form
          id="share-search"
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
          class="border-b border-line px-4 py-2"
        >
          <label class="flex items-center gap-2">
            <span class="text-sm font-semibold">To:</span>
            <input
              name="q"
              value={@query}
              placeholder="Search…"
              autocomplete="off"
              phx-debounce="200"
              class="min-w-0 flex-1 border-0 bg-transparent p-1 text-sm focus:ring-0 focus:outline-none"
              aria-label="Search people"
            />
          </label>
        </form>
        <ul class="max-h-80 overflow-y-auto py-1" id="share-results">
          <li :for={u <- @results}>
            <button
              type="button"
              phx-click="toggle"
              phx-value-id={u.id}
              phx-target={@myself}
              class="flex w-full cursor-pointer items-center gap-3 px-4 py-2 text-left hover:bg-sunken"
            >
              <.avatar user={u} size="md" />
              <span class="min-w-0 flex-1">
                <.username user={u} class="font-semibold text-sm" />
                <span class="block truncate text-sm text-muted">{u.name}</span>
              </span>
              <span class={[
                "grid size-6 place-items-center rounded-full ring-2",
                u.id in @selected && "bg-action text-action-ink ring-action",
                u.id not in @selected && "ring-line"
              ]}>
                <.icon :if={u.id in @selected} name="hero-check-mini" class="size-4" />
              </span>
            </button>
          </li>
          <li :if={@results == []} class="px-4 py-6 text-center text-sm text-muted">
            No accounts found.
          </li>
        </ul>
        <div class="space-y-2 border-t border-line p-4">
          <input
            :if={@selected != []}
            name="note"
            form="share-send"
            placeholder="Write a message…"
            value={@note}
            class="block w-full rounded-lg border-0 bg-sunken px-3 py-2 text-sm ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
          />
          <form id="share-send" phx-submit="send" phx-target={@myself}>
            <.button variant="primary" class="w-full" disabled={@selected == []}>
              {if length(@selected) > 1, do: "Send separately", else: "Send"}
            </.button>
          </form>
          <button
            type="button"
            id="share-copy"
            phx-hook="Copy"
            data-copy={url(~p"/p/#{@post.id}")}
            data-copied-label="Link copied"
            class="flex w-full cursor-pointer items-center justify-center gap-2 py-1 text-sm font-semibold text-action"
          >
            <.icon name="hero-link" class="size-4" /> Copy link
          </button>
        </div>
      </.modal>
    </div>
    """
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    results =
      if String.trim(q) == "",
        do: default_people(socket.assigns.current_user),
        else:
          q
          |> Accounts.search_users(12)
          |> Enum.reject(&(&1.id == socket.assigns.current_user.id))

    {:noreply, assign(socket, query: q, results: results)}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    id = String.to_integer(id)

    selected =
      if id in socket.assigns.selected,
        do: List.delete(socket.assigns.selected, id),
        else: socket.assigns.selected ++ [id]

    {:noreply, assign(socket, :selected, selected)}
  end

  def handle_event("send", params, socket) do
    me = socket.assigns.current_user

    sent =
      socket.assigns.selected
      |> Enum.map(&Accounts.get_user/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.count(fn u ->
        with {:ok, c} <- Messaging.get_or_create_direct(me, u),
             {:ok, _} <-
               Messaging.share_post(me, c, socket.assigns.post.id, blank_to_nil(params["note"])) do
          true
        else
          _ -> false
        end
      end)

    send(self(), {:share_sent, sent})
    {:noreply, socket}
  end

  def handle_event("close", _, socket) do
    send(self(), {:share_closed})
    {:noreply, socket}
  end

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(s), do: if(String.trim(s) == "", do: nil, else: s)
end
