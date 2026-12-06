defmodule ApertureWeb.ProfileLive do
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Posts, Social, Stories, Messaging}

  @page 24

  @impl true
  def mount(%{"username" => username}, _session, socket) do
    viewer = viewer(socket)

    case Accounts.get_user_by_username(username) do
      nil ->
        {:ok, assign(socket, not_found: true, page_title: "Not found", profile: nil)}

      profile ->
        # Someone who blocked the viewer is invisible to them.
        if viewer && Social.blocking?(profile, viewer) do
          {:ok, assign(socket, not_found: true, page_title: "Not found", profile: nil)}
        else
          {:ok, socket |> assign(not_found: false, menu_open: false) |> load_profile(profile)}
        end
    end
  end

  defp viewer(socket), do: socket.assigns.current_scope && socket.assigns.current_scope.user

  defp load_profile(socket, profile) do
    viewer = viewer(socket)
    profile = Accounts.get_user!(profile.id)
    can_view = Social.can_view_content?(viewer, profile)
    own? = !!(viewer && viewer.id == profile.id)

    socket
    |> assign(:profile, profile)
    |> assign(:page_title, "#{profile.name || profile.username} (@#{profile.username})")
    |> assign(:own?, own?)
    |> assign(:can_view, can_view)
    |> assign(:status, Social.follow_status(viewer, profile))
    |> assign(:follows_you, viewer && !own? && Social.follows_you?(viewer, profile))
    |> assign(:blocking, Social.blocking?(viewer, profile))
    |> assign(:mute, Social.get_mute(viewer, profile))
    |> assign(:close_friend, viewer && !own? && Social.close_friend?(viewer, profile))
    |> assign(
      :favorite,
      viewer && match?(%{favorite: true}, Social.get_follow(viewer.id, profile.id))
    )
    |> assign(:posts_count, Posts.count_visible_posts(profile))
    |> assign(:scheduled_count, if(own?, do: Posts.count_scheduled(profile), else: 0))
    |> assign(:has_story, Stories.has_active_stories?(viewer, profile))
    |> assign(:story_seen, Stories.all_seen?(viewer, profile))
    |> assign(:highlights, Stories.list_highlights(viewer, profile))
    |> assign(
      :mutuals,
      if(viewer && !own?, do: Social.mutual_followers(viewer, profile), else: [])
    )
  end

  @impl true
  def handle_params(_params, _uri, %{assigns: %{not_found: true}} = socket),
    do: {:noreply, socket}

  def handle_params(_params, _uri, socket) do
    action = socket.assigns.live_action
    tab = if action in [:posts, :reels, :tagged], do: action, else: socket.assigns[:tab] || :posts

    socket =
      socket
      |> assign(:people, people(socket, action))
      |> then(fn s ->
        if s.assigns[:tab] != tab or is_nil(s.assigns[:cursor_loaded]),
          do: load_grid(s, tab),
          else: s
      end)

    {:noreply, socket}
  end

  defp people(socket, :followers) do
    if socket.assigns.can_view,
      do: Social.list_followers(socket.assigns.profile, limit: 200),
      else: []
  end

  defp people(socket, :following) do
    if socket.assigns.can_view,
      do: Social.list_following(socket.assigns.profile, limit: 200),
      else: []
  end

  defp people(_socket, _), do: nil

  defp load_grid(socket, tab, cursor \\ nil) do
    posts =
      Posts.list_profile_posts(viewer(socket), socket.assigns.profile, tab,
        limit: @page,
        cursor: cursor
      )

    socket
    |> assign(:tab, tab)
    |> assign(:cursor_loaded, true)
    |> stream(:posts, posts, reset: is_nil(cursor))
    |> assign(:cursor, if(length(posts) == @page, do: Posts.cursor_for(posts)))
    |> then(fn s -> if is_nil(cursor), do: assign(s, :grid_empty?, posts == []), else: s end)
  end

  ## Events

  @impl true
  def handle_event("load_more", _, %{assigns: %{cursor: nil}} = socket), do: {:noreply, socket}

  def handle_event("load_more", _, socket),
    do: {:noreply, load_grid(socket, socket.assigns.tab, socket.assigns.cursor)}

  def handle_event(event, params, socket) when event in ~w(follow unfollow) do
    with %{} = me <- viewer(socket) do
      target =
        case params do
          %{"username" => name} -> Accounts.get_user_by_username(name)
          _ -> socket.assigns.profile
        end

      if event == "follow", do: Social.follow(me, target), else: Social.unfollow(me, target)

      socket =
        if target.id == socket.assigns.profile.id do
          socket |> load_profile(socket.assigns.profile) |> load_grid(socket.assigns.tab)
        else
          assign(socket, :people, people(socket, socket.assigns.live_action))
        end

      {:noreply, socket}
    else
      _ -> {:noreply, push_navigate(socket, to: ~p"/accounts/login")}
    end
  end

  def handle_event("remove_follower", %{"username" => name}, socket) do
    with true <- socket.assigns.own?, %{} = u <- Accounts.get_user_by_username(name) do
      Social.remove_follower(viewer(socket), u)

      {:noreply,
       socket
       |> load_profile(socket.assigns.profile)
       |> assign(:people, people(socket, :followers))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("toggle_menu", _, socket),
    do: {:noreply, assign(socket, :menu_open, !socket.assigns.menu_open)}

  def handle_event("menu", %{"action" => "report"}, socket) do
    p = socket.assigns.profile

    {:noreply,
     push_navigate(socket, to: ~p"/report/user/#{p.id}?#{%{return_to: ~p"/#{p.username}"}}")}
  end

  def handle_event("menu", %{"action" => action}, socket) do
    me = viewer(socket)
    p = socket.assigns.profile

    {result, flash} =
      case action do
        "block" ->
          {Social.block(me, p), "Blocked #{p.username}."}

        "unblock" ->
          {Social.unblock(me, p), "Unblocked #{p.username}."}

        "mute" ->
          {Social.mute(me, p), "Muted. You won't see their posts or stories in your feed."}

        "unmute" ->
          {Social.unmute(me, p), "Unmuted #{p.username}."}

        "close_friend" ->
          {Social.add_close_friend(me, p), "Added to Close Friends."}

        "remove_close_friend" ->
          {Social.remove_close_friend(me, p), "Removed from Close Friends."}

        "favorite" ->
          {Social.toggle_favorite(me, p), "Updated Favorites."}

        _ ->
          {:ok, nil}
      end

    socket =
      case result do
        {:error, _} -> put_flash(socket, :error, "That didn't work.")
        _ -> if flash, do: put_flash(socket, :info, flash), else: socket
      end

    {:noreply,
     socket |> assign(:menu_open, false) |> load_profile(p) |> load_grid(socket.assigns.tab)}
  end

  def handle_event("message", _, socket) do
    with %{} = me <- viewer(socket),
         {:ok, convo} <- Messaging.get_or_create_direct(me, socket.assigns.profile) do
      {:noreply, push_navigate(socket, to: ~p"/direct/t/#{convo.id}")}
    else
      nil -> {:noreply, push_navigate(socket, to: ~p"/accounts/login")}
      _ -> {:noreply, put_flash(socket, :error, "You can't message this account.")}
    end
  end

  ## Render

  @impl true
  def render(%{not_found: true} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav}>
      <.empty_state icon="hero-no-symbol" title="This page isn't available">
        The link may be broken, or the account may have been removed.
        <.link navigate={~p"/"} class="font-semibold text-action">Go home</.link>
      </.empty_state>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={if(@own?, do: :profile)}
    >
      <header class="px-4 pt-6 sm:px-8 md:pt-4">
        <div class="flex items-start gap-6 sm:gap-20">
          <div class="shrink-0 sm:pl-10">
            <%= if @has_story do %>
              <.link navigate={~p"/stories/#{@profile.username}"} aria-label="View story">
                <.avatar user={@profile} size="xxl" ring={if(@story_seen, do: :seen, else: :unseen)} />
              </.link>
            <% else %>
              <.avatar user={@profile} size="xxl" />
            <% end %>
          </div>

          <div class="min-w-0 flex-1">
            <div class="flex flex-wrap items-center gap-2 sm:gap-3">
              <h1 class="mr-2 flex items-center gap-1.5 text-xl">
                <span class="truncate">{@profile.username}</span>
                <.verified :if={@profile.is_verified} />
                <span
                  :if={@profile.account_type == "agent"}
                  class="rounded bg-sunken px-1.5 py-0.5 text-[11px] font-semibold text-muted"
                >AI agent</span>
              </h1>
              <%= if @own? do %>
                <.button size="sm" navigate={~p"/accounts/edit"}>Edit profile</.button>
                <.button size="sm" navigate={~p"/studio"}>
                  Studio<span
                    :if={@scheduled_count > 0}
                    class="ml-1 rounded-full bg-stamp px-1.5 text-[11px] text-white"
                  >{@scheduled_count}</span>
                </.button>
              <% else %>
                <%= if @blocking do %>
                  <.button size="sm" variant="primary" phx-click="menu" phx-value-action="unblock">Unblock</.button>
                <% else %>
                  <.follow_button :if={@current_scope} user={@profile} status={@status} size="sm" />
                  <.button
                    :if={!@current_scope}
                    size="sm"
                    variant="primary"
                    navigate={~p"/accounts/login"}
                  >Follow</.button>
                  <.button :if={@current_scope} size="sm" phx-click="message">Message</.button>
                <% end %>
                <div :if={@current_scope} class="relative">
                  <button
                    type="button"
                    phx-click="toggle_menu"
                    class="cursor-pointer rounded-lg p-1.5 hover:bg-sunken"
                    aria-label="More options"
                    aria-expanded={to_string(@menu_open)}
                  >
                    <.icon name="hero-ellipsis-horizontal" class="size-6" />
                  </button>
                  <div
                    :if={@menu_open}
                    phx-click-away="toggle_menu"
                    class="absolute right-0 z-20 mt-1 w-56 overflow-hidden rounded-xl bg-surface py-1 text-sm shadow-xl ring-1 ring-line"
                    role="menu"
                  >
                    <.menu_item
                      :if={@status == :following}
                      action="favorite"
                      label={if(@favorite, do: "Remove from Favorites", else: "Add to Favorites")}
                    />
                    <.menu_item
                      action={if(@close_friend, do: "remove_close_friend", else: "close_friend")}
                      label={
                        if(@close_friend,
                          do: "Remove from Close Friends",
                          else: "Add to Close Friends"
                        )
                      }
                    />
                    <.menu_item
                      action={if(@mute, do: "unmute", else: "mute")}
                      label={if(@mute, do: "Unmute", else: "Mute")}
                    />
                    <.menu_item action="report" label="Report" danger />
                    <.menu_item
                      action={if(@blocking, do: "unblock", else: "block")}
                      label={if(@blocking, do: "Unblock", else: "Block")}
                      danger
                    />
                  </div>
                </div>
              <% end %>
            </div>

            <ul class="mt-5 hidden gap-10 text-[15px] sm:flex">
              <li>
                <span class="font-semibold">{count(@posts_count)}</span> {if @posts_count == 1,
                  do: "post",
                  else: "posts"}
              </li>
              <li>
                <.link patch={~p"/#{@profile.username}/followers"}><span class="font-semibold">{count(
                  @profile.followers_count
                )}</span>
                followers</.link>
              </li>
              <li>
                <.link patch={~p"/#{@profile.username}/following"}><span class="font-semibold">{count(
                  @profile.following_count
                )}</span>
                following</.link>
              </li>
            </ul>

            <div class="mt-4 hidden text-sm sm:block">
              <.bio profile={@profile} mutuals={@mutuals} follows_you={@follows_you} />
            </div>
          </div>
        </div>
        <div class="mt-4 text-sm sm:hidden">
          <.bio profile={@profile} mutuals={@mutuals} follows_you={@follows_you} />
        </div>
      </header>

      <nav
        :if={@highlights != [] or @own?}
        aria-label="Highlights"
        class="no-scrollbar mt-8 flex gap-6 overflow-x-auto px-4 sm:px-12"
      >
        <.link
          :for={{h, cover} <- Enum.map(@highlights, &{&1, Stories.highlight_cover(&1)})}
          navigate={~p"/stories/highlights/#{h.id}"}
          class="flex w-[72px] shrink-0 flex-col items-center gap-1.5 sm:w-[88px]"
        >
          <span class="story-ring story-ring--seen inline-block">
            <img
              :if={cover}
              src={Aperture.Media.thumb_url(cover)}
              alt=""
              class="size-16 rounded-full object-cover sm:size-[77px]"
            />
            <span :if={!cover} class="block size-16 rounded-full bg-sunken sm:size-[77px]" />
          </span>
          <span class="w-full truncate text-center text-xs font-semibold">{h.title}</span>
        </.link>
        <.link
          :if={@own?}
          navigate={~p"/studio/stories"}
          class="flex w-[72px] shrink-0 flex-col items-center gap-1.5 sm:w-[88px]"
        >
          <span class="grid size-[69px] place-items-center rounded-full ring-1 ring-line sm:size-[82px]"><.icon
            name="hero-plus"
            class="size-8 text-muted"
          /></span>
          <span class="text-xs font-semibold">New</span>
        </.link>
      </nav>

      <ul class="mt-6 flex justify-around border-t border-line py-3 text-center text-sm sm:hidden">
        <li>
          <span class="block font-semibold">{count(@posts_count)}</span><span class="text-muted">posts</span>
        </li>
        <li>
          <.link patch={~p"/#{@profile.username}/followers"}><span class="block font-semibold">{count(
            @profile.followers_count
          )}</span><span class="text-muted">followers</span></.link>
        </li>
        <li>
          <.link patch={~p"/#{@profile.username}/following"}><span class="block font-semibold">{count(
            @profile.following_count
          )}</span><span class="text-muted">following</span></.link>
        </li>
      </ul>

      <%= if @can_view do %>
        <nav
          class="mt-2 flex justify-center gap-14 border-t border-line text-xs font-semibold tracking-wide sm:mt-10"
          aria-label="Profile sections"
        >
          <.tab_link
            to={~p"/#{@profile.username}"}
            active={@tab == :posts}
            icon="hero-squares-2x2"
            label="Posts"
          />
          <.tab_link
            to={~p"/#{@profile.username}/reels"}
            active={@tab == :reels}
            icon="hero-film"
            label="Reels"
          />
          <.tab_link
            :if={@own?}
            to={~p"/saved"}
            active={false}
            icon="hero-bookmark"
            label="Saved"
            navigate
          />
          <.tab_link
            to={~p"/#{@profile.username}/tagged"}
            active={@tab == :tagged}
            icon="hero-user-circle"
            label="Tagged"
          />
        </nav>

        <div :if={@grid_empty?}>
          <.empty_state icon={tab_icon(@tab)} title={empty_title(@tab, @own?)}>
            <%= if @own? and @tab != :tagged do %>
              <.link navigate={~p"/create"} class="font-semibold text-action">Share your first {if @tab ==
                                                                                                     :reels,
                                                                                                   do:
                                                                                                     "reel",
                                                                                                   else:
                                                                                                     "photo"}</.link>
            <% end %>
          </.empty_state>
        </div>
        <div
          id="profile-grid"
          phx-update="stream"
          phx-viewport-bottom={@cursor && "load_more"}
          class="grid grid-cols-3 gap-0.5 sm:gap-1"
        >
          <.grid_tile :for={{id, post} <- @streams.posts} id={id} post={post} />
        </div>
      <% else %>
        <div class="mt-10 border-t border-line">
          <.empty_state icon="hero-lock-closed" title="This account is private">
            {if @status == :requested,
              do: "Your follow request is pending.",
              else: "Follow this account to see their photos and videos."}
          </.empty_state>
        </div>
      <% end %>

      <.modal
        :if={@people}
        id="people-modal"
        show
        title={if(@live_action == :followers, do: "Followers", else: "Following")}
        on_cancel={JS.patch(~p"/#{@profile.username}")}
      >
        <ul class="max-h-[60vh] overflow-y-auto py-2" id="people-list">
          <li :for={u <- @people} class="flex items-center gap-3 px-4 py-2">
            <.link navigate={~p"/#{u.username}"}><.avatar user={u} size="md" /></.link>
            <div class="min-w-0 flex-1 text-sm leading-tight">
              <.link navigate={~p"/#{u.username}"}><.username user={u} /></.link>
              <p class="truncate text-muted">{u.name}</p>
            </div>
            <.button
              :if={@own? and @live_action == :followers}
              size="sm"
              phx-click="remove_follower"
              phx-value-username={u.username}
            >Remove</.button>
            <.follow_button
              :if={@current_scope && !(@own? and @live_action == :followers)}
              user={u}
              status={Social.follow_status(@current_scope.user, u)}
              size="sm"
            />
          </li>
          <li :if={@people == []} class="px-4 py-10 text-center text-sm text-muted">
            {if @can_view, do: "Nobody here yet.", else: "This account is private."}
          </li>
        </ul>
      </.modal>
    </Layouts.app>
    """
  end

  attr :profile, :map, required: true
  attr :mutuals, :list, default: []
  attr :follows_you, :boolean, default: false

  defp bio(assigns) do
    ~H"""
    <p :if={@profile.name} class="font-semibold">
      {@profile.name}<span :if={@profile.pronouns} class="ml-2 font-normal text-muted">{@profile.pronouns}</span>
    </p>
    <p :if={@profile.bio} class="rich mt-0.5 whitespace-pre-line">{rich(@profile.bio)}</p>
    <a
      :if={@profile.website}
      href={@profile.website}
      rel="nofollow noopener"
      target="_blank"
      class="mt-0.5 flex items-center gap-1 font-semibold text-action"
    >
      <.icon name="hero-link-mini" class="size-4" />{String.replace(
        @profile.website,
        ~r{^https?://(www\.)?},
        ""
      )}
    </a>
    <p :if={@follows_you} class="mt-1.5 text-xs text-muted">Follows you</p>
    <p :if={@mutuals != []} class="mt-1.5 text-xs text-muted">
      Followed by
      <span class="font-semibold text-ink">{Enum.map_join(@mutuals, ", ", & &1.username)}</span>
    </p>
    """
  end

  attr :to, :string, required: true
  attr :active, :boolean, default: false
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :navigate, :boolean, default: false

  defp tab_link(assigns) do
    ~H"""
    <.link
      patch={!@navigate && @to}
      navigate={@navigate && @to}
      class={[
        "-mt-px flex items-center gap-1.5 border-t py-4",
        @active && "border-ink text-ink",
        !@active && "border-transparent text-muted"
      ]}
      aria-current={@active && "page"}
    >
      <.icon name={@icon} class="size-4" /><span>{@label}</span>
    </.link>
    """
  end

  attr :action, :string, required: true
  attr :label, :string, required: true
  attr :danger, :boolean, default: false

  defp menu_item(assigns) do
    ~H"""
    <button
      type="button"
      role="menuitem"
      phx-click="menu"
      phx-value-action={@action}
      class={[
        "block w-full cursor-pointer px-4 py-2.5 text-left hover:bg-sunken",
        @danger && "font-semibold text-heart"
      ]}
    >
      {@label}
    </button>
    """
  end

  defp tab_icon(:reels), do: "hero-film"
  defp tab_icon(:tagged), do: "hero-user-circle"
  defp tab_icon(_), do: "hero-camera"

  defp empty_title(:reels, _), do: "No reels yet"
  defp empty_title(:tagged, true), do: "Photos of you"
  defp empty_title(:tagged, false), do: "No tagged posts"
  defp empty_title(_, true), do: "Share photos"
  defp empty_title(_, false), do: "No posts yet"
end
