defmodule ApertureWeb.StoryLive do
  @moduledoc "Full-screen story and highlight viewer."
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Stories}
  alias Aperture.Stories.Story

  @reactions ~w(😂 😮 😍 😢 👏 🔥 🎉 💯)

  @impl true
  def mount(params, _session, socket) do
    viewer = viewer(socket)

    {stories, owner, title, close_to, next_users} =
      case socket.assigns.live_action do
        :highlight ->
          case Stories.get_visible_highlight(viewer, params["highlight_id"]) do
            {:ok, h} ->
              {Enum.map(h.items, & &1.story), h.user, h.title, ~p"/#{h.user.username}", []}

            _ ->
              {[], nil, nil, ~p"/", []}
          end

        :user ->
          case Accounts.get_user_by_username(params["username"]) do
            nil ->
              {[], nil, nil, ~p"/", []}

            owner ->
              tray_after =
                if viewer do
                  tray = Stories.tray(viewer) |> Enum.map(& &1.user.username)
                  tray |> Enum.drop_while(&(&1 != owner.username)) |> Enum.drop(1)
                else
                  []
                end

              {Stories.list_active_stories(viewer, owner), owner, nil, ~p"/", tray_after}
          end
      end

    start =
      case params["story_id"] do
        nil -> Enum.find_index(stories, &(!&1.viewed_by_viewer)) || 0
        id -> Enum.find_index(stories, &(to_string(&1.id) == id)) || 0
      end

    socket =
      socket
      |> assign(:page_title, if(owner, do: "Stories • #{owner.username}", else: "Stories"))
      |> assign(
        stories: stories,
        owner: owner,
        title: title,
        close_to: close_to,
        next_users: next_users
      )
      |> assign(index: start, viewers: nil, highlight_picker: false, reactions: @reactions)

    if stories == [] do
      {:ok,
       socket |> put_flash(:info, "No stories to show right now.") |> push_navigate(to: close_to)}
    else
      {:ok, mark_current(socket)}
    end
  end

  defp viewer(socket), do: socket.assigns.current_scope && socket.assigns.current_scope.user
  defp current(socket), do: Enum.at(socket.assigns.stories, socket.assigns.index)

  defp mark_current(socket) do
    if (v = viewer(socket)) && connected?(socket), do: Stories.mark_viewed(v, current(socket))
    socket
  end

  @impl true
  def handle_event("next", _, socket) do
    %{index: i, stories: stories} = socket.assigns

    cond do
      i + 1 < length(stories) ->
        {:noreply, socket |> assign(index: i + 1, viewers: nil) |> mark_current()}

      next = List.first(socket.assigns.next_users) ->
        {:noreply, push_navigate(socket, to: ~p"/stories/#{next}")}

      true ->
        {:noreply, push_navigate(socket, to: socket.assigns.close_to)}
    end
  end

  def handle_event("prev", _, socket) do
    {:noreply, socket |> assign(index: max(socket.assigns.index - 1, 0), viewers: nil)}
  end

  def handle_event("close", _, socket),
    do: {:noreply, push_navigate(socket, to: socket.assigns.close_to)}

  def handle_event("react", %{"emoji" => emoji}, socket) do
    with %{} = me <- viewer(socket), {:ok, _} <- Stories.react(me, current(socket), emoji) do
      {:noreply, put_flash(socket, :info, "Sent #{emoji}")}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("reply", %{"text" => text}, socket) do
    with %{} = me <- viewer(socket),
         false <- String.trim(text) == "",
         {:ok, _} <- Stories.reply(me, current(socket), text) do
      {:noreply, put_flash(socket, :info, "Reply sent.")}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("viewers", _, socket) do
    {:noreply, assign(socket, :viewers, Stories.list_viewers(viewer(socket), current(socket)))}
  end

  def handle_event("hide_viewers", _, socket), do: {:noreply, assign(socket, :viewers, nil)}

  def handle_event("delete", _, socket) do
    story = current(socket)
    {:ok, _} = Stories.delete_story(viewer(socket), story)
    stories = List.delete_at(socket.assigns.stories, socket.assigns.index)

    if stories == [] do
      {:noreply,
       socket |> put_flash(:info, "Story deleted.") |> push_navigate(to: socket.assigns.close_to)}
    else
      {:noreply,
       socket
       |> assign(stories: stories, index: min(socket.assigns.index, length(stories) - 1))
       |> put_flash(:info, "Story deleted.")}
    end
  end

  def handle_event("highlight_picker", _, socket) do
    user = viewer(socket)

    {:noreply,
     assign(socket, highlight_picker: true, my_highlights: Stories.list_highlights(user, user))}
  end

  def handle_event("close_picker", _, socket),
    do: {:noreply, assign(socket, :highlight_picker, false)}

  def handle_event("add_to_highlight", params, socket) do
    user = viewer(socket)
    story = current(socket)

    result =
      case params do
        %{"highlight_id" => id} ->
          with {:ok, h} <- Stories.get_own_highlight(user, id),
               do: Stories.update_highlight(user, h, %{"add_story_ids" => [story.id]})

        %{"title" => title} ->
          Stories.create_highlight(user, %{"title" => title, "story_ids" => [story.id]})
      end

    case result do
      {:ok, h} ->
        {:noreply,
         socket |> assign(:highlight_picker, false) |> put_flash(:info, "Added to #{h.title}.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Couldn't add to highlight.")}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:story, Enum.at(assigns.stories, assigns.index))
      |> assign(
        :own?,
        assigns.current_scope && assigns.owner &&
          assigns.current_scope.user.id == assigns.owner.id
      )

    ~H"""
    <div class="fixed inset-0 z-50 flex items-center justify-center bg-[#0d0d0f] text-white">
      <.link
        navigate={~p"/"}
        class="absolute top-5 left-5 hidden text-white md:block"
        aria-label="Aperture home"
      ><Layouts.wordmark /></.link>
      <button
        type="button"
        phx-click="close"
        class="absolute top-4 right-4 z-10 cursor-pointer rounded-full p-2 hover:bg-white/10"
        aria-label="Close stories"
      >
        <.icon name="hero-x-mark" class="size-7" />
      </button>
      <button
        :if={@index > 0}
        type="button"
        phx-click="prev"
        class="absolute left-[calc(50%-min(28vh,250px)-3.5rem)] hidden size-9 cursor-pointer place-items-center rounded-full bg-white/80 text-black md:grid"
        aria-label="Previous story"
      >
        <.icon name="hero-chevron-left-mini" class="size-6" />
      </button>
      <button
        type="button"
        phx-click="next"
        class="absolute right-[calc(50%-min(28vh,250px)-3.5rem)] hidden size-9 cursor-pointer place-items-center rounded-full bg-white/80 text-black md:grid"
        aria-label="Next story"
      >
        <.icon name="hero-chevron-right-mini" class="size-6" />
      </button>

      <div
        id="story-player"
        phx-hook="StoryPlayer"
        class="relative h-dvh w-full overflow-hidden bg-black md:h-[min(92vh,890px)] md:w-auto md:rounded-xl"
        style="aspect-ratio: 9 / 16"
        role="region"
        aria-roledescription="story"
        aria-label={"Story #{@index + 1} of #{length(@stories)} by #{@owner.username}"}
      >
        <div data-stage class="absolute inset-0 select-none" id={"stage-#{@story.id}"}>
          <%= if @story.media && @story.media.kind == "video" do %>
            <video
              data-story-video
              src={Aperture.Media.url(@story.media.path)}
              poster={Aperture.Media.poster_url(@story.media)}
              class="h-full w-full object-contain"
              playsinline
              aria-label={@story.media.alt_text || "Story video"}
            />
          <% else %>
            <img
              :if={@story.media}
              src={Aperture.Media.display_url(@story.media)}
              alt={@story.media.alt_text || @story.caption || "Story"}
              class="h-full w-full object-contain"
              draggable="false"
            />
          <% end %>
        </div>

        <div class="pointer-events-none absolute inset-x-0 top-0 bg-gradient-to-b from-black/60 to-transparent px-3 pt-3 pb-10">
          <div class="flex gap-1" aria-hidden="true">
            <div
              :for={{s, i} <- Enum.with_index(@stories)}
              class="h-0.5 flex-1 overflow-hidden rounded-full bg-white/35"
            >
              <div :if={i < @index} class="h-full w-full bg-white" />
              <div
                :if={i == @index}
                id={"progress-#{s.id}"}
                data-active-progress
                class="story-progress-run h-full w-full bg-white"
              />
            </div>
          </div>
          <div class="pointer-events-auto mt-3 flex items-center gap-2 text-sm">
            <.link navigate={~p"/#{@owner.username}"} class="flex items-center gap-2"><.avatar
              user={@owner}
              size="sm"
            /><.username user={@owner} /></.link>
            <span class="text-white/70">{ago(@story.display_at)}</span>
            <span :if={@title} class="text-white/70">· {@title}</span>
            <span
              :if={@story.audience == "close_friends"}
              class="rounded-full bg-[#1fa855] px-2 py-0.5 text-[11px] font-semibold"
            >Close Friends</span>
          </div>
        </div>

        <.date_stamp
          at={@story.display_at}
          scheduled={DateTime.compare(@story.display_at, DateTime.utc_now()) == :gt}
          class="absolute right-4 bottom-24"
        />

        <p
          :if={@story.caption}
          class="pointer-events-none absolute inset-x-6 top-1/2 -translate-y-1/2 text-center text-xl font-bold [text-shadow:0_1px_8px_rgba(0,0,0,.6)]"
        >
          {@story.caption}
        </p>

        <a
          :if={@story.link_url}
          href={@story.link_url}
          target="_blank"
          rel="noopener nofollow"
          class="absolute bottom-24 left-1/2 flex max-w-[70%] -translate-x-1/2 items-center gap-1.5 rounded-lg bg-white px-3 py-2 text-sm font-semibold text-[#2747e8] shadow-lg"
        >
          <.icon name="hero-link-mini" class="size-4 shrink-0" /><span class="truncate">{String.replace(
            @story.link_url,
            ~r{^https?://(www\.)?},
            ""
          )}</span>
        </a>

        <div class="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/70 to-transparent px-3 pt-10 pb-4">
          <%= cond do %>
            <% @own? -> %>
              <div class="flex items-center justify-between text-sm">
                <button
                  type="button"
                  phx-click="viewers"
                  class="flex cursor-pointer items-center gap-1.5 font-semibold"
                >
                  <.icon name="hero-eye" class="size-5" />{pluralize(
                    @story.views_count,
                    "viewer",
                    "viewers"
                  )}
                </button>
                <div class="flex gap-2">
                  <button
                    type="button"
                    phx-click="highlight_picker"
                    class="flex cursor-pointer flex-col items-center text-xs"
                  ><.icon name="hero-heart" class="size-6" />Highlight</button>
                  <button
                    type="button"
                    phx-click="delete"
                    data-confirm="Delete this story?"
                    class="flex cursor-pointer flex-col items-center text-xs"
                  ><.icon name="hero-trash" class="size-6" />Delete</button>
                </div>
              </div>
            <% @current_scope -> %>
              <div class="mb-2 flex justify-between px-1">
                <button
                  :for={e <- @reactions}
                  type="button"
                  phx-click="react"
                  phx-value-emoji={e}
                  class="cursor-pointer text-2xl transition-transform hover:scale-125"
                  aria-label={"React #{e}"}
                >{e}</button>
              </div>
              <form id={"reply-#{@story.id}"} phx-submit="reply" class="flex items-center gap-2">
                <input
                  data-reply
                  name="text"
                  placeholder={"Reply to #{@owner.username}…"}
                  autocomplete="off"
                  maxlength="1000"
                  class="min-w-0 flex-1 rounded-full border border-white/60 bg-transparent px-4 py-2 text-sm text-white placeholder:text-white/70 focus:border-white focus:ring-0 focus:outline-none"
                />
                <button class="cursor-pointer p-1" aria-label="Send reply"><.icon
                  name="hero-paper-airplane"
                  class="size-6 -rotate-12"
                /></button>
              </form>
            <% true -> %>
              <p class="text-center text-sm">
                <.link navigate={~p"/accounts/login"} class="font-semibold underline">Log in</.link>
                to reply.
              </p>
          <% end %>
        </div>

        <div
          :if={@viewers}
          class="absolute inset-x-0 bottom-0 z-10 max-h-[60%] overflow-y-auto rounded-t-2xl bg-white text-black"
          role="dialog"
          aria-label="Viewers"
        >
          <div class="flex items-center justify-between border-b border-black/10 px-4 py-3">
            <h2 class="font-bold">Viewers</h2>
            <button
              type="button"
              phx-click="hide_viewers"
              class="cursor-pointer"
              aria-label="Close viewers"
            ><.icon name="hero-x-mark" class="size-5" /></button>
          </div>
          <ul class="py-1">
            <li :for={v <- @viewers} class="flex items-center gap-3 px-4 py-2 text-sm">
              <.avatar user={v.viewer} size="sm" />
              <span class="flex-1 font-semibold">{v.viewer.username}</span>
              <span :if={v.reaction} class="text-xl">{v.reaction}</span>
            </li>
            <li :if={@viewers == []} class="px-4 py-6 text-center text-sm text-black/60">
              No viewers yet.
            </li>
          </ul>
        </div>

        <div
          :if={@highlight_picker}
          class="absolute inset-x-0 bottom-0 z-10 rounded-t-2xl bg-white p-4 text-black"
          role="dialog"
          aria-label="Add to highlight"
        >
          <div class="mb-3 flex items-center justify-between">
            <h2 class="font-bold">Add to highlight</h2>
            <button type="button" phx-click="close_picker" class="cursor-pointer" aria-label="Close"><.icon
              name="hero-x-mark"
              class="size-5"
            /></button>
          </div>
          <div class="no-scrollbar flex gap-3 overflow-x-auto pb-3">
            <button
              :for={h <- @my_highlights}
              type="button"
              phx-click="add_to_highlight"
              phx-value-highlight_id={h.id}
              class="flex w-16 shrink-0 cursor-pointer flex-col items-center gap-1 text-xs"
            >
              <% cover = Stories.highlight_cover(h) %>
              <img
                :if={cover}
                src={Aperture.Media.thumb_url(cover)}
                alt=""
                class="size-14 rounded-full object-cover ring-1 ring-black/10"
              />
              <span class="w-full truncate text-center">{h.title}</span>
            </button>
          </div>
          <form id="new-highlight" phx-submit="add_to_highlight" class="flex gap-2">
            <input
              name="title"
              placeholder="New highlight name"
              maxlength="32"
              required
              class="min-w-0 flex-1 rounded-lg border-0 bg-black/5 px-3 py-2 text-sm focus:ring-2 focus:ring-[#2747e8] focus:outline-none"
            />
            <button class="cursor-pointer rounded-lg bg-[#2747e8] px-4 text-sm font-semibold text-white">Add</button>
          </form>
        </div>
      </div>
    </div>
    <Layouts.flash_group flash={@flash} />
    """
  end

  @doc false
  def active?(%Story{} = s), do: Story.active?(s)
end
