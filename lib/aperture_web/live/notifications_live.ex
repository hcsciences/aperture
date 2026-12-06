defmodule ApertureWeb.NotificationsLive do
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Notifications, Social}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    if connected?(socket), do: Notifications.mark_all_read(user)

    {:ok,
     socket
     |> assign(:page_title, "Notifications")
     |> assign(:requests, Social.list_follow_requests(user))
     |> load()}
  end

  defp load(socket) do
    user = socket.assigns.current_scope.user
    items = Notifications.list_notifications(user, limit: 100)
    now = DateTime.utc_now()

    groups =
      items
      |> Enum.group_by(fn n ->
        days = DateTime.diff(now, n.inserted_at, :day)

        cond do
          days < 1 -> "Today"
          days < 7 -> "This week"
          days < 30 -> "This month"
          true -> "Earlier"
        end
      end)

    ordered =
      for k <- ["Today", "This week", "This month", "Earlier"],
          Map.has_key?(groups, k),
          do: {k, groups[k]}

    following =
      items
      |> Enum.map(& &1.actor)
      |> Enum.uniq_by(& &1.id)
      |> Map.new(&{&1.id, Social.follow_status(user, &1)})

    assign(socket, groups: ordered, follow_status: following)
  end

  @impl true
  def handle_event(event, %{"username" => name}, socket)
      when event in ~w(accept decline follow unfollow) do
    me = socket.assigns.current_scope.user

    with %{} = u <- Accounts.get_user_by_username(name) do
      case event do
        "accept" -> Social.accept_request(me, u)
        "decline" -> Social.decline_request(me, u)
        "follow" -> Social.follow(me, u)
        "unfollow" -> Social.unfollow(me, u)
      end
    end

    {:noreply, socket |> assign(:requests, Social.list_follow_requests(me)) |> load()}
  end

  @impl true
  def handle_info({:notification, _}, socket) do
    Notifications.mark_all_read(socket.assigns.current_scope.user)
    {:noreply, load(socket)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={:notifications}
      mode={:narrow}
    >
      <div class="px-4 pt-4 sm:px-0">
        <h1 class="text-xl font-bold tracking-tight">Notifications</h1>

        <section :if={@requests != []} class="mt-6">
          <h2 class="mb-2 font-semibold">Follow requests</h2>
          <ul class="space-y-1">
            <li :for={u <- @requests} class="flex items-center gap-3 py-1.5">
              <.link navigate={~p"/#{u.username}"}><.avatar user={u} size="md" /></.link>
              <div class="min-w-0 flex-1 text-sm">
                <.username user={u} /><p class="truncate text-muted">{u.name}</p>
              </div>
              <.button size="sm" variant="primary" phx-click="accept" phx-value-username={u.username}>Confirm</.button>
              <.button size="sm" phx-click="decline" phx-value-username={u.username}>Delete</.button>
            </li>
          </ul>
        </section>

        <div :if={@groups == [] and @requests == []}>
          <.empty_state icon="hero-heart" title="Activity on your posts">
            When someone likes or comments on your posts, follows you, or mentions you, you'll see it here.
          </.empty_state>
        </div>

        <section
          :for={{label, items} <- @groups}
          class="mt-6 border-t border-line pt-4 first:border-0"
        >
          <h2 class="mb-2 font-semibold">{label}</h2>
          <ul
            class="space-y-1"
            id={"notifications-#{label |> String.downcase() |> String.replace(" ", "-")}"}
          >
            <li :for={n <- items} id={"n-#{n.id}"} class="flex items-center gap-3 py-1.5">
              <.link navigate={~p"/#{n.actor.username}"}><.avatar user={n.actor} size="md" /></.link>
              <p class="min-w-0 flex-1 text-sm">
                <.link navigate={~p"/#{n.actor.username}"} class="font-semibold">{n.actor.username}</.link>
                {Notifications.describe(n)}
                <time class="text-muted" datetime={DateTime.to_iso8601(n.inserted_at)}>{ago(
                  n.inserted_at
                )}</time>
              </p>
              <%= cond do %>
                <% n.type == "report" -> %>
                  <.link
                    navigate={~p"/admin/reports"}
                    class="rounded-full bg-sunken px-3 py-1.5 text-sm font-semibold"
                  >Review</.link>
                <% n.post && n.post.media != [] -> %>
                  <.link navigate={post_path(n.post)}><img
                    src={Aperture.Media.thumb_url(hd(n.post.media))}
                    alt=""
                    class="size-11 rounded object-cover"
                  /></.link>
                <% n.type in ["follow", "follow_accept"] -> %>
                  <.follow_button user={n.actor} status={@follow_status[n.actor.id]} size="sm" />
                <% true -> %>
              <% end %>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
