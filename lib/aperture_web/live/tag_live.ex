defmodule ApertureWeb.TagLive do
  @moduledoc "Hashtag and location pages."
  use ApertureWeb, :live_view

  alias Aperture.Posts

  @page 30

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, :sort, :top)}

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :hashtag ->
          tag = params["tag"] |> String.trim_leading("#") |> String.downcase()
          sort = if params["sort"] == "recent", do: :recent, else: :top

          socket
          |> assign(page_title: "##{tag}", tag: tag, location: nil, sort: sort)
          |> assign(:total, Posts.count_hashtag_posts(viewer(socket), tag))

        :location ->
          socket
          |> assign(
            page_title: params["location"],
            tag: nil,
            location: params["location"],
            total: nil
          )
      end

    {:noreply, load(socket, nil)}
  end

  defp viewer(socket), do: socket.assigns.current_scope && socket.assigns.current_scope.user

  defp load(socket, cursor) do
    posts =
      case socket.assigns.live_action do
        :hashtag ->
          Posts.hashtag_posts(viewer(socket), socket.assigns.tag,
            sort: socket.assigns.sort,
            limit: @page,
            cursor: cursor
          )

        :location ->
          Posts.location_posts(viewer(socket), socket.assigns.location,
            limit: @page,
            cursor: cursor
          )
      end

    socket
    |> stream(:posts, posts, reset: is_nil(cursor))
    |> assign(
      :cursor,
      if(length(posts) == @page and socket.assigns.sort != :top, do: Posts.cursor_for(posts))
    )
    |> then(fn s -> if is_nil(cursor), do: assign(s, :empty?, posts == []), else: s end)
  end

  @impl true
  def handle_event("load_more", _, %{assigns: %{cursor: nil}} = socket), do: {:noreply, socket}
  def handle_event("load_more", _, socket), do: {:noreply, load(socket, socket.assigns.cursor)}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:explore}>
      <header class="flex items-center gap-6 px-4 py-6 sm:px-8">
        <span class="grid size-20 shrink-0 place-items-center rounded-full ring-1 ring-line sm:size-36">
          <%= if @tag do %>
            <span class="text-4xl font-light sm:text-6xl">#</span>
          <% else %>
            <.icon name="hero-map-pin" class="size-10 sm:size-14" />
          <% end %>
        </span>
        <div>
          <h1 class="text-2xl font-bold tracking-tight sm:text-3xl">
            {if @tag, do: "##{@tag}", else: @location}
          </h1>
          <p :if={@total} class="mt-1 text-muted">{pluralize(@total, "post", "posts")}</p>
        </div>
      </header>

      <nav
        :if={@tag}
        class="flex justify-center gap-14 border-t border-line text-xs font-semibold"
        aria-label="Sort"
      >
        <.link
          :for={{s, label} <- [top: "Top posts", recent: "Recent"]}
          patch={~p"/explore/tags/#{@tag}?#{[sort: s]}"}
          class={[
            "-mt-px border-t py-4",
            @sort == s && "border-ink",
            @sort != s && "border-transparent text-muted"
          ]}
        >{label}</.link>
      </nav>

      <div :if={@empty?}>
        <.empty_state icon="hero-photo" title="No posts yet">
          Posts you can see will show up here.
        </.empty_state>
      </div>
      <div
        id="tag-grid"
        phx-update="stream"
        phx-viewport-bottom={@cursor && "load_more"}
        class="grid grid-cols-3 gap-0.5 sm:gap-1"
      >
        <.grid_tile :for={{id, post} <- @streams.posts} id={id} post={post} />
      </div>
    </Layouts.app>
    """
  end
end
