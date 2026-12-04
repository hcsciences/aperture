defmodule ApertureWeb.StudioLive do
  @moduledoc """
  The creator studio: scheduled posts, drafts, the archive, the story archive
  (with highlight building), and a calendar of every post by display date.
  """
  use ApertureWeb, :live_view

  alias Aperture.{Media, Posts, Stories}
  alias Aperture.Posts.Post

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, selected: MapSet.new(), highlight_title: "")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket |> assign(:selected, MapSet.new()) |> load(socket.assigns.live_action, params)}
  end

  defp me(socket), do: socket.assigns.current_scope.user

  defp load(socket, :scheduled, _),
    do:
      assign(socket,
        page_title: "Scheduled",
        posts: Posts.list_scheduled(me(socket), limit: 200),
        stories: Stories.list_scheduled_stories(me(socket))
      )

  defp load(socket, :drafts, _),
    do: assign(socket, page_title: "Drafts", posts: Posts.list_drafts(me(socket), limit: 200))

  defp load(socket, :archive, _),
    do: assign(socket, page_title: "Archive", posts: Posts.list_archived(me(socket), limit: 200))

  defp load(socket, :stories, _) do
    user = me(socket)

    assign(socket,
      page_title: "Story archive",
      stories: Stories.list_archive(user, limit: 300),
      highlights: Stories.list_highlights(user, user)
    )
  end

  defp load(socket, :calendar, params) do
    today = Date.utc_today()

    month =
      case Date.from_iso8601((params["month"] || "") <> "-01") do
        {:ok, d} -> d
        _ -> Date.beginning_of_month(today)
      end

    first = Date.beginning_of_month(month)
    last = Date.end_of_month(month)
    from = DateTime.new!(Date.add(first, -7), ~T[00:00:00], "Etc/UTC")
    to = DateTime.new!(Date.add(last, 7), ~T[23:59:59], "Etc/UTC")

    posts =
      me(socket)
      |> Posts.list_own_posts(from: from, to: to, limit: 1000)
      |> Enum.reject(&(&1.status == "draft"))

    by_day = Enum.group_by(posts, &DateTime.to_date(&1.display_at))

    # Weeks start on Sunday.
    lead = rem(Date.day_of_week(first), 7)
    grid_start = Date.add(first, -lead)
    weeks = grid_start |> Stream.iterate(&Date.add(&1, 1)) |> Enum.take(42) |> Enum.chunk_every(7)

    weeks =
      if Enum.all?(List.last(weeks), &(&1.month != month.month)),
        do: Enum.drop(weeks, -1),
        else: weeks

    assign(socket,
      page_title: "Calendar",
      month: first,
      weeks: weeks,
      by_day: by_day,
      today: today,
      month_count:
        Enum.count(
          posts,
          &(&1.display_at |> DateTime.to_date() |> Date.beginning_of_month() == first)
        )
    )
  end

  ## Events

  @impl true
  def handle_event("publish_now", %{"id" => id}, socket) do
    with {:ok, post} <- Posts.get_own_post(me(socket), id),
         {:ok, _} <-
           Posts.update_post(me(socket), post, %{
             "status" => "published",
             "display_at" => DateTime.utc_now()
           }) do
      {:noreply,
       socket |> put_flash(:info, "Published.") |> load(socket.assigns.live_action, %{})}
    else
      _ -> {:noreply, put_flash(socket, :error, "Couldn't publish that post.")}
    end
  end

  def handle_event("unarchive", %{"id" => id}, socket) do
    with {:ok, post} <- Posts.get_own_post(me(socket), id),
         {:ok, _} <- Posts.unarchive_post(me(socket), post) do
      {:noreply, socket |> put_flash(:info, "Back on your profile.") |> load(:archive, %{})}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("delete_story", %{"id" => id}, socket) do
    with %{} = story <- Enum.find(socket.assigns.stories, &(to_string(&1.id) == id)) do
      Stories.delete_story(me(socket), story)
    end

    {:noreply, load(socket, socket.assigns.live_action, %{})}
  end

  def handle_event("toggle_story", %{"id" => id}, socket) do
    id = String.to_integer(id)
    sel = socket.assigns.selected

    {:noreply,
     assign(
       socket,
       :selected,
       if(MapSet.member?(sel, id), do: MapSet.delete(sel, id), else: MapSet.put(sel, id))
     )}
  end

  def handle_event("create_highlight", %{"title" => title}, socket) do
    ids = MapSet.to_list(socket.assigns.selected)

    case Stories.create_highlight(me(socket), %{"title" => title, "story_ids" => ids}) do
      {:ok, h} ->
        {:noreply,
         socket
         |> put_flash(:info, "Highlight \"#{h.title}\" created.")
         |> assign(:selected, MapSet.new())
         |> load(:stories, %{})}

      {:error, msg} when is_binary(msg) ->
        {:noreply, put_flash(socket, :error, msg)}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "Give the highlight a name and pick at least one story.")}
    end
  end

  def handle_event("add_to_highlight", %{"highlight_id" => hid}, socket) do
    with {:ok, h} <- Stories.get_own_highlight(me(socket), hid),
         {:ok, h} <-
           Stories.update_highlight(me(socket), h, %{
             "add_story_ids" => MapSet.to_list(socket.assigns.selected)
           }) do
      {:noreply,
       socket
       |> put_flash(:info, "Added to #{h.title}.")
       |> assign(:selected, MapSet.new())
       |> load(:stories, %{})}
    else
      _ -> {:noreply, put_flash(socket, :error, "Couldn't update that highlight.")}
    end
  end

  def handle_event("delete_highlight", %{"id" => hid}, socket) do
    with {:ok, h} <- Stories.get_own_highlight(me(socket), hid),
         do: Stories.delete_highlight(me(socket), h)

    {:noreply, load(socket, :stories, %{})}
  end

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:studio}>
      <div class="px-4 pt-4 sm:px-0">
        <div class="flex flex-wrap items-end justify-between gap-3">
          <div>
            <h1 class="text-xl font-bold tracking-tight">Studio</h1>
            <p class="text-sm text-muted">Everything you've made, on your timeline.</p>
          </div>
          <.button variant="primary" size="sm" navigate={~p"/create"}><.icon
            name="hero-plus"
            class="size-4"
          /> Create</.button>
        </div>

        <nav
          class="no-scrollbar mt-5 flex gap-1 overflow-x-auto border-b border-line text-sm font-semibold"
          aria-label="Studio sections"
        >
          <.link
            :for={{action, label, path} <- tabs()}
            patch={path}
            class={[
              "-mb-px shrink-0 border-b-2 px-3 py-2.5",
              @live_action == action && "border-ink",
              @live_action != action && "border-transparent text-muted hover:text-ink"
            ]}
            aria-current={@live_action == action && "page"}
          >{label}</.link>
        </nav>
      </div>

      <div class="mt-6 px-4 sm:px-0">
        <%= case @live_action do %>
          <% :calendar -> %>
            <.calendar
              month={@month}
              weeks={@weeks}
              by_day={@by_day}
              today={@today}
              month_count={@month_count}
            />
          <% :stories -> %>
            <.story_archive stories={@stories} highlights={@highlights} selected={@selected} />
          <% action -> %>
            <section :if={action == :scheduled and @stories != []} class="mb-8">
              <h2 class="mb-3 font-semibold">Scheduled stories</h2>
              <div class="no-scrollbar flex gap-3 overflow-x-auto">
                <div :for={s <- @stories} class="w-28 shrink-0">
                  <img
                    :if={s.media}
                    src={Media.thumb_url(s.media)}
                    alt=""
                    class="aspect-[9/16] w-full rounded-lg bg-sunken object-cover"
                  />
                  <.date_stamp at={s.display_at} scheduled inline class="mt-1 block text-xs" />
                  <button
                    type="button"
                    phx-click="delete_story"
                    phx-value-id={s.id}
                    data-confirm="Delete this scheduled story?"
                    class="cursor-pointer text-xs text-muted hover:text-heart"
                  >Delete</button>
                </div>
              </div>
            </section>
            <div :if={@posts == []}>
              <.empty_state icon={empty_icon(action)} title={empty_title(action)}>
                {empty_body(action)}
              </.empty_state>
            </div>
            <ul class="divide-y divide-line" id={"studio-#{action}"}>
              <li :for={p <- @posts} id={"studio-post-#{p.id}"} class="flex items-center gap-4 py-3">
                <.link navigate={post_path(p)} class="shrink-0">
                  <img
                    src={p.media |> List.first() |> Media.thumb_url()}
                    alt=""
                    class="h-20 w-15 rounded-md bg-sunken object-cover"
                  />
                </.link>
                <div class="min-w-0 flex-1">
                  <.date_stamp at={p.display_at} scheduled={Post.scheduled?(p)} inline />
                  <p class="mt-1 line-clamp-2 text-sm">{p.caption || "No caption"}</p>
                  <p class="mt-0.5 text-xs text-muted">
                    {String.capitalize(p.kind)}
                    <span :if={action == :scheduled}> · goes live {ago_or_in(p.display_at)}</span>
                    <span :if={action != :scheduled}> · {long_datetime(p.display_at)}</span>
                  </p>
                </div>
                <div class="flex shrink-0 flex-col gap-1.5 sm:flex-row">
                  <.button size="sm" navigate={~p"/p/#{p.id}/edit"}>Edit</.button>
                  <.button
                    :if={action in [:scheduled, :drafts]}
                    size="sm"
                    variant="primary"
                    phx-click="publish_now"
                    phx-value-id={p.id}
                    data-confirm="Publish this now?"
                  >Publish now</.button>
                  <.button
                    :if={action == :archive}
                    size="sm"
                    phx-click="unarchive"
                    phx-value-id={p.id}
                  >Show on profile</.button>
                </div>
              </li>
            </ul>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  defp tabs do
    [
      {:scheduled, "Scheduled", ~p"/studio"},
      {:calendar, "Calendar", ~p"/studio/calendar"},
      {:drafts, "Drafts", ~p"/studio/drafts"},
      {:archive, "Archive", ~p"/studio/archive"},
      {:stories, "Story archive", ~p"/studio/stories"}
    ]
  end

  defp empty_icon(:scheduled), do: "hero-clock"
  defp empty_icon(:drafts), do: "hero-pencil-square"
  defp empty_icon(:archive), do: "hero-archive-box"

  defp empty_title(:scheduled), do: "Nothing scheduled"
  defp empty_title(:drafts), do: "No drafts"
  defp empty_title(:archive), do: "Nothing archived"

  defp empty_body(:scheduled),
    do: "Pick a future date when you create a post and it waits here until then."

  defp empty_body(:drafts), do: "Save a post as a draft to finish it later."

  defp empty_body(:archive),
    do: "Archived posts are hidden from your profile but keep their likes and comments."

  defp ago_or_in(dt) do
    secs = DateTime.diff(dt, DateTime.utc_now())

    cond do
      secs < 3600 -> "in #{max(div(secs, 60), 1)} min"
      secs < 86_400 -> "in #{div(secs, 3600)} h"
      true -> "in #{div(secs, 86_400)} days"
    end
  end

  attr :month, Date, required: true
  attr :weeks, :list, required: true
  attr :by_day, :map, required: true
  attr :today, Date, required: true
  attr :month_count, :integer, required: true

  defp calendar(assigns) do
    assigns =
      assign(assigns,
        prev:
          assigns.month |> Date.add(-1) |> Date.beginning_of_month() |> Calendar.strftime("%Y-%m"),
        next:
          assigns.month |> Date.add(32) |> Date.beginning_of_month() |> Calendar.strftime("%Y-%m")
      )

    ~H"""
    <div class="flex items-center justify-between">
      <div>
        <h2 class="text-lg font-semibold">{Calendar.strftime(@month, "%B %Y")}</h2>
        <p class="text-sm text-muted">{pluralize(@month_count, "post", "posts")} dated this month</p>
      </div>
      <div class="flex items-center gap-1">
        <.link
          patch={~p"/studio/calendar?#{[month: @prev]}"}
          class="rounded-full p-2 hover:bg-sunken"
          aria-label="Previous month"
        ><.icon name="hero-chevron-left" class="size-5" /></.link>
        <.link
          patch={~p"/studio/calendar"}
          class="rounded-full px-3 py-1.5 text-sm font-semibold hover:bg-sunken"
        >Today</.link>
        <.link
          patch={~p"/studio/calendar?#{[month: @next]}"}
          class="rounded-full p-2 hover:bg-sunken"
          aria-label="Next month"
        ><.icon name="hero-chevron-right" class="size-5" /></.link>
      </div>
    </div>

    <div
      class="mt-4 overflow-hidden rounded-xl ring-1 ring-line"
      role="grid"
      aria-label={"Posts in #{Calendar.strftime(@month, "%B %Y")}"}
    >
      <div class="grid grid-cols-7 bg-sunken text-center text-xs font-semibold text-muted" role="row">
        <div :for={d <- ~w(Sun Mon Tue Wed Thu Fri Sat)} class="py-2" role="columnheader">{d}</div>
      </div>
      <div :for={week <- @weeks} class="grid grid-cols-7 border-t border-line" role="row">
        <div
          :for={day <- week}
          role="gridcell"
          class={[
            "min-h-24 border-l border-line p-1.5 first:border-l-0 sm:min-h-28",
            day.month != @month.month && "bg-sunken/50 text-muted"
          ]}
        >
          <div class="flex items-center justify-between">
            <span class={[
              "grid size-6 place-items-center rounded-full text-xs",
              day == @today && "bg-action font-bold text-action-ink"
            ]}>{day.day}</span>
          </div>
          <div class="mt-1 flex flex-wrap gap-1">
            <.link
              :for={p <- Map.get(@by_day, day, [])}
              navigate={post_path(p)}
              class={[
                "relative block size-9 overflow-hidden rounded ring-2 sm:size-11",
                Post.scheduled?(p) && "ring-stamp",
                !Post.scheduled?(p) && p.status == "archived" && "opacity-50 ring-line",
                !Post.scheduled?(p) && p.status != "archived" && "ring-transparent"
              ]}
              title={"#{long_datetime(p.display_at)}: #{p.caption || String.capitalize(p.kind)}"}
            >
              <img
                src={p.media |> List.first() |> Media.thumb_url()}
                alt={p.caption || "Post"}
                class="h-full w-full object-cover"
              />
            </.link>
          </div>
        </div>
      </div>
    </div>
    <p class="mt-3 flex flex-wrap gap-4 text-xs text-muted">
      <span class="flex items-center gap-1.5"><span class="size-3 rounded-sm ring-2 ring-stamp" />
      Scheduled</span>
      <span class="flex items-center gap-1.5"><span class="size-3 rounded-sm bg-sunken opacity-50 ring-1 ring-line" />
      Archived</span>
      <span>Every post appears on its display date, including backdated ones.</span>
    </p>
    """
  end

  attr :stories, :list, required: true
  attr :highlights, :list, required: true
  attr :selected, :any, required: true

  defp story_archive(assigns) do
    ~H"""
    <section :if={@highlights != []} class="mb-6">
      <h2 class="mb-3 font-semibold">Highlights</h2>
      <div class="no-scrollbar flex gap-4 overflow-x-auto pb-1">
        <div
          :for={h <- @highlights}
          class="group flex w-20 shrink-0 flex-col items-center gap-1 text-xs"
        >
          <.link navigate={~p"/stories/highlights/#{h.id}"} class="block">
            <% cover = Stories.highlight_cover(h) %>
            <img
              :if={cover}
              src={Media.thumb_url(cover)}
              alt=""
              class="size-16 rounded-full object-cover ring-1 ring-line ring-offset-2 ring-offset-paper"
            />
            <span :if={!cover} class="block size-16 rounded-full bg-sunken" />
          </.link>
          <span class="w-full truncate text-center font-semibold">{h.title}</span>
          <button
            type="button"
            phx-click="delete_highlight"
            phx-value-id={h.id}
            data-confirm={"Delete the highlight \"#{h.title}\"?"}
            class="cursor-pointer text-muted opacity-0 group-hover:opacity-100 focus:opacity-100 hover:text-heart"
          >Delete</button>
        </div>
      </div>
    </section>

    <div
      :if={MapSet.size(@selected) > 0}
      class="sticky top-2 z-10 mb-4 flex flex-wrap items-center gap-3 rounded-xl bg-surface p-3 shadow-lg ring-1 ring-line"
    >
      <span class="text-sm font-semibold">{pluralize(MapSet.size(@selected), "story", "stories")} selected</span>
      <form id="highlight-create" phx-submit="create_highlight" class="flex flex-1 gap-2">
        <input
          name="title"
          required
          maxlength="32"
          placeholder="New highlight name"
          class="min-w-0 flex-1 rounded-lg border-0 bg-sunken px-3 py-1.5 text-sm ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
        />
        <.button size="sm" variant="primary">Create highlight</.button>
      </form>
      <form :if={@highlights != []} id="highlight-add" phx-change="add_to_highlight">
        <select
          name="highlight_id"
          class="rounded-lg border-0 bg-sunken py-1.5 pr-8 pl-3 text-sm ring-1 ring-line"
          aria-label="Add to existing highlight"
        >
          <option value="">Add to…</option>
          <option :for={h <- @highlights} value={h.id}>{h.title}</option>
        </select>
      </form>
    </div>

    <p class="mb-3 text-sm text-muted">
      Only you can see your story archive. Select stories to build a highlight.
    </p>
    <div :if={@stories == []}>
      <.empty_state icon="hero-archive-box" title="No stories yet">
        Stories you share are kept here after they disappear.
      </.empty_state>
    </div>
    <div class="grid grid-cols-3 gap-1 sm:grid-cols-5">
      <button
        :for={s <- @stories}
        type="button"
        phx-click="toggle_story"
        phx-value-id={s.id}
        id={"archive-story-#{s.id}"}
        class={[
          "relative cursor-pointer overflow-hidden rounded-md bg-sunken text-left ring-offset-2 ring-offset-paper",
          MapSet.member?(@selected, s.id) && "ring-2 ring-action"
        ]}
        aria-pressed={to_string(MapSet.member?(@selected, s.id))}
        aria-label={"Story from #{long_date(s.display_at)}"}
      >
        <img
          :if={s.media}
          src={Media.thumb_url(s.media)}
          alt=""
          class="aspect-[9/16] w-full object-cover"
        />
        <.date_stamp
          at={s.display_at}
          scheduled={DateTime.compare(s.display_at, DateTime.utc_now()) == :gt}
          class="absolute top-1.5 left-1.5 scale-75 origin-top-left"
        />
        <span :if={MapSet.member?(@selected, s.id)} class="absolute top-1.5 right-1.5 text-action"><.icon
          name="hero-check-circle-solid"
          class="size-6 drop-shadow"
        /></span>
        <span
          :if={s.audience == "close_friends"}
          class="absolute bottom-1.5 left-1.5 rounded-full bg-[#1fa855] px-1.5 text-[10px] font-semibold text-white"
        >Close Friends</span>
      </button>
    </div>
    """
  end
end
