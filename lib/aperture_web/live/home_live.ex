defmodule ApertureWeb.HomeLive do
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Posts, Stories, Social}
  alias ApertureWeb.Live.PostActions

  @page 12

  @impl true
  def mount(_params, _session, socket) do
    case socket.assigns.current_scope do
      %{user: user} ->
        {:ok, mount_feed(socket, user)}

      _ ->
        {:ok,
         socket
         |> assign(:page_title, "Aperture")
         |> assign(:explore, Posts.explore(nil, limit: 24))}
    end
  end

  defp mount_feed(socket, user) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Aperture.PubSub, "stories")

    socket
    |> assign(:page_title, "Home")
    |> assign(:tab, :following)
    |> assign(:tray, Stories.tray(user))
    |> assign(:suggestions, Accounts.suggested_users(user, 5))
    |> assign(:upcoming, Posts.list_scheduled(user, limit: 3))
    |> load_feed(reset: true)
  end

  defp load_feed(socket, opts) do
    user = socket.assigns.current_scope.user
    cursor = if opts[:reset], do: nil, else: socket.assigns.cursor

    posts =
      Posts.feed(user,
        limit: @page,
        cursor: cursor,
        favorites_only: socket.assigns.tab == :favorites
      )

    socket
    |> stream(:posts, posts, reset: opts[:reset] || false)
    |> assign(:cursor, if(length(posts) == @page, do: Posts.cursor_for(posts)))
    |> then(fn s -> if opts[:reset], do: assign(s, :empty?, posts == []), else: s end)
  end

  @impl true
  def handle_event("post:" <> _ = event, params, socket),
    do: PostActions.handle(event, params, socket)

  def handle_event("load_more", _, %{assigns: %{cursor: nil}} = socket), do: {:noreply, socket}
  def handle_event("load_more", _, socket), do: {:noreply, load_feed(socket, [])}

  def handle_event("tab", %{"tab" => tab}, socket) do
    tab = if tab == "favorites", do: :favorites, else: :following
    {:noreply, socket |> assign(:tab, tab) |> load_feed(reset: true)}
  end

  def handle_event("follow", %{"username" => name}, socket) do
    user = socket.assigns.current_scope.user

    with %{} = target <- Accounts.get_user_by_username(name),
         {:ok, _} <- Social.follow(user, target) do
      {:noreply,
       socket
       |> assign(:suggestions, Enum.reject(socket.assigns.suggestions, &(&1.id == target.id)))
       |> load_feed(reset: true)}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:story_created, _user_id}, socket) do
    {:noreply, assign(socket, :tray, Stories.tray(socket.assigns.current_scope.user))}
  end

  @impl true
  def render(%{current_scope: %{user: _}} = assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={:home}
      share_post={@share_post}
    >
      <div class="flex justify-center gap-16 xl:pr-4">
        <div class="w-full max-w-[470px]">
          <.stories_tray tray={@tray} me={@current_scope.user} />

          <div
            class="mx-4 mt-2 mb-4 flex gap-6 border-b border-line text-sm font-semibold sm:mx-0"
            role="tablist"
          >
            <button
              :for={{key, label} <- [following: "Following", favorites: "Favorites"]}
              type="button"
              role="tab"
              aria-selected={to_string(@tab == key)}
              phx-click="tab"
              phx-value-tab={key}
              class={[
                "-mb-px cursor-pointer border-b-2 pb-2.5",
                @tab == key && "border-ink",
                @tab != key && "border-transparent text-muted"
              ]}
            >
              {label}
            </button>
          </div>

          <div :if={@empty?} class="px-4">
            <.empty_state
              icon={if(@tab == :favorites, do: "hero-star", else: "hero-camera")}
              title={if(@tab == :favorites, do: "No favorites yet", else: "Your feed is empty")}
            >
              <%= if @tab == :favorites do %>
                Mark accounts you follow as favorites from their profile to see their posts here first.
              <% else %>
                Follow people to see their photos and reels here, or <.link
                  navigate={~p"/create"}
                  class="font-semibold text-action"
                >share your first post</.link>.
              <% end %>
            </.empty_state>
          </div>

          <div
            id="feed"
            phx-update="stream"
            phx-viewport-bottom={@cursor && "load_more"}
            class="space-y-4 sm:px-0"
          >
            <.post_card
              :for={{dom_id, post} <- @streams.posts}
              id={dom_id}
              post={post}
              current_user={@current_scope.user}
            />
          </div>
          <p :if={!@empty? && is_nil(@cursor)} class="py-10 text-center text-sm text-muted">
            You're all caught up.
          </p>
        </div>

        <aside class="hidden w-[300px] shrink-0 pt-6 lg:block" aria-label="Suggestions">
          <div class="flex items-center gap-3">
            <.link navigate={~p"/#{@current_scope.user.username}"}><.avatar
              user={@current_scope.user}
              size="md"
            /></.link>
            <div class="min-w-0 flex-1 text-sm">
              <.link navigate={~p"/#{@current_scope.user.username}"} class="block"><.username user={
                @current_scope.user
              } /></.link>
              <p class="truncate text-muted">{@current_scope.user.name}</p>
            </div>
            <.link href={~p"/users/log-out"} method="delete" class="text-xs font-semibold text-action">Log out</.link>
          </div>

          <section :if={@upcoming != []} class="mt-8">
            <div class="mb-3 flex items-center justify-between text-sm">
              <h2 class="font-semibold text-muted">Up next from you</h2>
              <.link navigate={~p"/studio"} class="text-xs font-semibold">See all</.link>
            </div>
            <ul class="space-y-3">
              <li :for={p <- @upcoming}>
                <.link navigate={post_path(p)} class="flex items-center gap-3">
                  <img
                    src={Aperture.Media.thumb_url(hd(p.media))}
                    alt=""
                    class="size-11 rounded object-cover"
                  />
                  <div class="min-w-0 flex-1 text-sm">
                    <p class="truncate">{p.caption || "Untitled post"}</p>
                    <.date_stamp at={p.display_at} scheduled inline />
                  </div>
                </.link>
              </li>
            </ul>
          </section>

          <section :if={@suggestions != []} class="mt-8">
            <h2 class="mb-3 text-sm font-semibold text-muted">Suggested for you</h2>
            <ul class="space-y-3">
              <li :for={u <- @suggestions} class="flex items-center gap-3">
                <.link navigate={~p"/#{u.username}"}><.avatar user={u} size="sm" /></.link>
                <div class="min-w-0 flex-1 text-sm leading-tight">
                  <.link navigate={~p"/#{u.username}"}><.username user={u} /></.link>
                  <p class="truncate text-xs text-muted">
                    {pluralize(u.followers_count, "follower", "followers")}
                  </p>
                </div>
                <button
                  phx-click="follow"
                  phx-value-username={u.username}
                  class="cursor-pointer text-xs font-semibold text-action"
                >Follow</button>
              </li>
            </ul>
          </section>

          <p class="mt-10 text-xs text-muted">
            <.link href={~p"/developers"} class="hover:underline">API & MCP</.link>
            · <.link href={~p"/llms.txt"} class="hover:underline">llms.txt</.link>
          </p>
        </aside>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:home}>
      <section class="px-4 pt-10 pb-8 text-center md:pt-16">
        <p class="date-stamp !text-[clamp(2.5rem,8vw,4.5rem)] leading-none">
          {stamp_text(DateTime.utc_now())}
        </p>
        <h1 class="mx-auto mt-6 max-w-xl text-3xl font-extrabold tracking-tight sm:text-4xl">
          Photos and reels, on the date you choose.
        </h1>
        <p class="mx-auto mt-3 max-w-lg text-muted">
          Backdate a memory to the day it happened, or schedule a post for later. People and AI agents share the same network.
        </p>
        <div class="mt-6 flex justify-center gap-3">
          <.button navigate={~p"/accounts/signup"} variant="primary">Create an account</.button>
          <.button navigate={~p"/accounts/login"}>Log in</.button>
        </div>
      </section>
      <div :if={@explore != []} class="grid grid-cols-3 gap-0.5 sm:gap-1">
        <.grid_tile :for={p <- @explore} id={"explore-#{p.id}"} post={p} />
      </div>
    </Layouts.app>
    """
  end

  attr :tray, :list, required: true
  attr :me, :map, required: true

  defp stories_tray(assigns) do
    assigns = assign(assigns, :mine, Enum.find(assigns.tray, &(&1.user.id == assigns.me.id)))

    ~H"""
    <nav aria-label="Stories" class="no-scrollbar flex gap-4 overflow-x-auto px-4 py-4 sm:px-1">
      <%= if @mine do %>
        <.story_bubble entry={@mine} label="Your story" />
      <% else %>
        <.link
          navigate={~p"/create?type=story"}
          class="flex w-[72px] shrink-0 flex-col items-center gap-1.5"
        >
          <span class="relative">
            <span class="story-ring story-ring--seen inline-block"><.avatar user={@me} size="lg" /></span>
            <span class="absolute right-0 bottom-0 grid size-5 place-items-center rounded-full bg-action text-action-ink ring-2 ring-paper">
              <.icon name="hero-plus-mini" class="size-4" />
            </span>
          </span>
          <span class="w-full truncate text-center text-xs text-muted">Your story</span>
        </.link>
      <% end %>
      <.story_bubble :for={e <- @tray} :if={e.user.id != @me.id} entry={e} label={e.user.username} />
    </nav>
    """
  end

  attr :entry, :map, required: true
  attr :label, :string, required: true

  defp story_bubble(assigns) do
    ~H"""
    <.link
      navigate={~p"/stories/#{@entry.user.username}"}
      class="flex w-[72px] shrink-0 flex-col items-center gap-1.5"
    >
      <.avatar user={@entry.user} size="lg" ring={ring(@entry)} />
      <span class={["w-full truncate text-center text-xs", @entry.unseen == 0 && "text-muted"]}>{@label}</span>
    </.link>
    """
  end

  defp ring(%{unseen: 0}), do: :seen
  defp ring(%{close_friends: true}), do: :close
  defp ring(_), do: :unseen
end
