defmodule ApertureWeb.ExploreLive do
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Posts, Social}

  @page 30

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:query, "")
     |> assign(:results, %{users: [], hashtags: [], locations: []})
     |> assign(:offset, 0)
     |> assign(:more?, true)
     |> stream(:posts, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :search ->
          q = params["q"] || ""

          socket
          |> assign(:page_title, "Search")
          |> assign(:query, q)
          |> assign(:results, search(socket, q))

        :index ->
          socket |> assign(:page_title, "Explore") |> load(reset: true)
      end

    {:noreply, socket}
  end

  defp viewer(socket), do: socket.assigns.current_scope && socket.assigns.current_scope.user

  defp search(_socket, ""), do: %{users: [], hashtags: [], locations: []}

  defp search(socket, q) do
    viewer = viewer(socket)

    users =
      q
      |> Accounts.search_users(20)
      |> Enum.reject(&(viewer && Social.blocked_between?(viewer.id, &1.id)))

    %{
      users: users,
      hashtags: Posts.search_hashtags(q, 8),
      locations: Posts.search_locations(q, 5)
    }
  end

  defp load(socket, opts) do
    offset = if opts[:reset], do: 0, else: socket.assigns.offset
    posts = Posts.explore(viewer(socket), limit: @page, offset: offset)

    socket
    |> stream(:posts, posts, reset: opts[:reset] || false)
    |> assign(:offset, offset + length(posts))
    |> assign(:more?, length(posts) == @page)
    |> then(fn s -> if opts[:reset], do: assign(s, :empty?, posts == []), else: s end)
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: ~p"/explore/search?#{[q: q]}", replace: true)}
  end

  def handle_event("load_more", _, %{assigns: %{more?: false}} = socket), do: {:noreply, socket}
  def handle_event("load_more", _, socket), do: {:noreply, load(socket, [])}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={if(@live_action == :search, do: :search, else: :explore)}
    >
      <form
        id="search-form"
        phx-change="search"
        phx-submit="search"
        class="px-4 pt-4 pb-4 sm:px-0"
        role="search"
      >
        <label class="flex items-center gap-2 rounded-lg bg-sunken px-3 py-2 ring-1 ring-line focus-within:ring-2 focus-within:ring-action">
          <.icon name="hero-magnifying-glass" class="size-5 text-muted" />
          <input
            name="q"
            value={@query}
            placeholder="Search accounts, #hashtags, places"
            autocomplete="off"
            phx-debounce="200"
            phx-focus={@live_action == :index && JS.patch(~p"/explore/search")}
            phx-mounted={@live_action == :search && JS.focus()}
            class="min-w-0 flex-1 border-0 bg-transparent p-0 text-[15px] focus:ring-0 focus:outline-none"
            aria-label="Search"
          />
        </label>
      </form>

      <%= if @live_action == :search do %>
        <div class="mx-auto max-w-xl px-2 sm:px-0" id="search-results">
          <p :if={@query == ""} class="px-2 py-10 text-center text-sm text-muted">
            Search for people by name or username, hashtags, and locations.
          </p>
          <p
            :if={
              @query != "" && @results.users == [] && @results.hashtags == [] &&
                @results.locations == []
            }
            class="px-2 py-10 text-center text-sm text-muted"
          >
            No results for "{@query}".
          </p>
          <ul class="divide-y divide-line">
            <li :for={h <- @results.hashtags}>
              <.link
                navigate={~p"/explore/tags/#{h.name}"}
                class="flex items-center gap-3 rounded-lg px-2 py-2.5 hover:bg-sunken"
              >
                <span class="grid size-11 place-items-center rounded-full ring-1 ring-line text-lg font-semibold">#</span>
                <span class="text-sm"><span class="block font-semibold">#{h.name}</span><span class="text-muted">{pluralize(
                  h.posts_count,
                  "post",
                  "posts"
                )}</span></span>
              </.link>
            </li>
            <li :for={u <- @results.users}>
              <.link
                navigate={~p"/#{u.username}"}
                class="flex items-center gap-3 rounded-lg px-2 py-2.5 hover:bg-sunken"
              >
                <.avatar user={u} size="md" />
                <span class="min-w-0 text-sm leading-tight">
                  <.username user={u} />
                  <span class="block truncate text-muted">{u.name}<span :if={u.name}> · </span>{pluralize(
                    u.followers_count,
                    "follower",
                    "followers"
                  )}</span>
                </span>
              </.link>
            </li>
            <li :for={l <- @results.locations}>
              <.link
                navigate={~p"/explore/locations/#{l.name}"}
                class="flex items-center gap-3 rounded-lg px-2 py-2.5 hover:bg-sunken"
              >
                <span class="grid size-11 place-items-center rounded-full ring-1 ring-line"><.icon
                  name="hero-map-pin"
                  class="size-5"
                /></span>
                <span class="text-sm"><span class="block font-semibold">{l.name}</span><span class="text-muted">{pluralize(
                  l.posts_count,
                  "post",
                  "posts"
                )}</span></span>
              </.link>
            </li>
          </ul>
        </div>
      <% else %>
        <div :if={@empty?}>
          <.empty_state icon="hero-globe-alt" title="Nothing to explore yet">
            Public posts from across Aperture will show up here.
          </.empty_state>
        </div>
        <div
          id="explore-grid"
          phx-update="stream"
          phx-viewport-bottom={@more? && "load_more"}
          class="grid grid-cols-3 gap-0.5 sm:gap-1"
        >
          <.grid_tile :for={{id, post} <- @streams.posts} id={id} post={post} />
        </div>
      <% end %>
    </Layouts.app>
    """
  end
end
