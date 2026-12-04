defmodule ApertureWeb.SavedLive do
  use ApertureWeb, :live_view

  alias Aperture.Posts

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, :page_title, "Saved")}

  @impl true
  def handle_params(params, _uri, socket) do
    user = socket.assigns.current_scope.user
    collections = Posts.list_collections(user)

    {collection, posts} =
      case params["collection_id"] do
        nil ->
          {nil, Posts.list_saved(user)}

        id ->
          case Posts.get_collection(user, id) do
            nil -> {nil, []}
            c -> {c, Posts.list_saved(user, collection_id: c.id)}
          end
      end

    {:noreply,
     assign(socket,
       collections: collections,
       collection: collection,
       posts: posts,
       new_open: false
     )}
  end

  @impl true
  def handle_event("toggle_new", _, socket),
    do: {:noreply, assign(socket, :new_open, !socket.assigns.new_open)}

  def handle_event("create", %{"name" => name}, socket) do
    case Posts.create_collection(socket.assigns.current_scope.user, %{"name" => name}) do
      {:ok, c} -> {:noreply, push_patch(socket, to: ~p"/saved/#{c.id}")}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Choose a different name.")}
    end
  end

  def handle_event("delete_collection", _, socket) do
    Posts.delete_collection(socket.assigns.current_scope.user, socket.assigns.collection)

    {:noreply,
     socket
     |> put_flash(:info, "Collection deleted. Its posts are still saved.")
     |> push_patch(to: ~p"/saved")}
  end

  def handle_event("move", %{"post_id" => post_id, "collection_id" => cid}, socket) do
    user = socket.assigns.current_scope.user

    with {:ok, post} <- Posts.get_visible_post(user, post_id),
         do: Posts.save_post(user, post, cid)

    {:noreply, put_flash(socket, :info, "Moved.")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav}>
      <div class="px-4 pt-4 sm:px-0">
        <div class="flex items-center justify-between">
          <h1 class="text-xl font-bold tracking-tight">
            <.link :if={@collection} patch={~p"/saved"} class="mr-1 text-muted">Saved ›</.link>{if @collection,
              do: @collection.name,
              else: "Saved"}
          </h1>
          <div class="flex gap-2">
            <.button
              :if={@collection}
              size="sm"
              variant="danger"
              phx-click="delete_collection"
              data-confirm="Delete this collection?"
            >Delete</.button>
            <.button :if={!@collection} size="sm" phx-click="toggle_new">New collection</.button>
          </div>
        </div>
        <form :if={@new_open} id="new-collection" phx-submit="create" class="mt-4 flex gap-2">
          <input
            name="name"
            placeholder="Collection name"
            maxlength="60"
            required
            phx-mounted={JS.focus()}
            class="min-w-0 flex-1 rounded-lg border-0 bg-sunken px-3 py-2 text-sm ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
          />
          <.button variant="primary">Create</.button>
        </form>

        <nav
          :if={!@collection and @collections != []}
          class="no-scrollbar mt-5 flex gap-3 overflow-x-auto"
          aria-label="Collections"
        >
          <.link
            :for={%{collection: c, count: n} <- @collections}
            patch={~p"/saved/#{c.id}"}
            class="shrink-0 rounded-full px-4 py-1.5 text-sm font-semibold ring-1 ring-line hover:bg-sunken"
          >
            {c.name} <span class="text-muted">{n}</span>
          </.link>
        </nav>
      </div>

      <p class="mt-4 px-4 text-sm text-muted sm:px-0">Only you can see what you've saved.</p>
      <div :if={@posts == []}>
        <.empty_state icon="hero-bookmark" title="Save posts for later">
          Tap the bookmark on any post to save it here.
        </.empty_state>
      </div>
      <div class="mt-4 grid grid-cols-3 gap-0.5 sm:gap-1">
        <div :for={p <- @posts} class="group relative">
          <.grid_tile id={"saved-#{p.id}"} post={p} />
          <form
            :if={@collections != [] and !@collection}
            id={"move-#{p.id}"}
            phx-change="move"
            class="absolute bottom-2 left-2 hidden group-hover:block"
          >
            <input type="hidden" name="post_id" value={p.id} />
            <select
              name="collection_id"
              class="rounded-md border-0 bg-white/90 py-0.5 pr-6 pl-2 text-xs text-black"
              aria-label="Move to collection"
            >
              <option value="">Move to…</option>
              <option :for={%{collection: c} <- @collections} value={c.id}>{c.name}</option>
            </select>
          </form>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
