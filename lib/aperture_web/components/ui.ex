defmodule ApertureWeb.UI do
  @moduledoc """
  Aperture's product components: avatars, the date stamp, post cards, grid
  tiles, modals and formatting helpers.
  """
  use Phoenix.Component
  use ApertureWeb, :verified_routes

  import ApertureWeb.CoreComponents
  alias Phoenix.LiveView.JS
  alias Aperture.Media
  alias Aperture.Posts.Post

  ## ── Formatting ───────────────────────────────────────────────────────

  @doc "Compact counts: 999, 1,204, 12.4K, 3.1M."
  def count(nil), do: "0"
  def count(n) when n < 10_000, do: delimit(n)
  def count(n) when n < 1_000_000, do: trim_decimal(n / 1000) <> "K"
  def count(n), do: trim_decimal(n / 1_000_000) <> "M"

  defp delimit(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp trim_decimal(f) do
    s = :erlang.float_to_binary(Float.floor(f, 1), decimals: 1)
    String.replace_suffix(s, ".0", "")
  end

  def pluralize(1, singular, _plural), do: "1 #{singular}"
  def pluralize(n, _singular, plural), do: "#{count(n)} #{plural}"

  @doc "Short relative time: now, 5m, 3h, 2d, 4w, or a date for older/future items."
  def ago(nil), do: ""

  def ago(%DateTime{} = dt) do
    diff = DateTime.diff(DateTime.utc_now(), dt, :second)

    cond do
      diff < 0 -> "in " <> in_future(-diff)
      diff < 60 -> "now"
      diff < 3600 -> "#{div(diff, 60)}m"
      diff < 86_400 -> "#{div(diff, 3600)}h"
      diff < 7 * 86_400 -> "#{div(diff, 86_400)}d"
      diff < 52 * 7 * 86_400 -> "#{div(diff, 7 * 86_400)}w"
      true -> long_date(dt)
    end
  end

  defp in_future(s) when s < 3600, do: "#{max(div(s, 60), 1)}m"
  defp in_future(s) when s < 86_400, do: "#{div(s, 3600)}h"
  defp in_future(s), do: "#{div(s, 86_400)}d"

  @months ~w(January February March April May June July August September October November December)

  def long_date(%DateTime{} = dt), do: "#{Enum.at(@months, dt.month - 1)} #{dt.day}, #{dt.year}"

  def long_datetime(%DateTime{} = dt) do
    hour = rem(dt.hour + 11, 12) + 1
    ampm = if dt.hour < 12, do: "AM", else: "PM"
    "#{long_date(dt)} at #{hour}:#{String.pad_leading(to_string(dt.minute), 2, "0")} #{ampm} UTC"
  end

  ## ── Date stamp ───────────────────────────────────────────────────────

  @doc """
  The film-camera date imprint: `'19 5 1`. Shows a post's creator-chosen date.
  Scheduled items render as an outlined stamp.
  """
  attr :at, DateTime, required: true
  attr :scheduled, :boolean, default: false
  attr :inline, :boolean, default: false
  attr :class, :any, default: nil

  def date_stamp(assigns) do
    ~H"""
    <time
      datetime={DateTime.to_iso8601(@at)}
      title={if(@scheduled, do: "Scheduled for ", else: "Shows as ") <> long_datetime(@at)}
      class={[
        "date-stamp",
        @scheduled && "date-stamp--scheduled",
        @inline && "date-stamp--inline",
        @class
      ]}
    >
      <span aria-hidden="true">{stamp_text(@at)}</span>
      <span class="sr-only">{long_date(@at)}</span>
    </time>
    """
  end

  def stamp_text(%DateTime{year: y, month: m, day: d}) do
    yy = y |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")
    "'#{yy} #{pad(m)} #{pad(d)}"
  end

  # Date-back cameras pad single digits with a blank segment, not a zero.
  defp pad(n) when n < 10, do: "!" <> Integer.to_string(n)
  defp pad(n), do: Integer.to_string(n)

  ## ── Avatars ──────────────────────────────────────────────────────────

  @doc "A round avatar, optionally wrapped in a story ring."
  attr :user, :map, required: true
  attr :size, :string, default: "md", values: ~w(xs sm md lg xl xxl)
  attr :ring, :atom, default: nil, values: [nil, :unseen, :seen, :close]
  attr :class, :any, default: nil

  def avatar(assigns) do
    assigns =
      assign(
        assigns,
        :dim,
        %{
          "xs" => "size-6",
          "sm" => "size-8",
          "md" => "size-10",
          "lg" => "size-14",
          "xl" => "size-20",
          "xxl" => "size-24 sm:size-36"
        }[assigns.size]
      )

    ~H"""
    <span class={[
      "inline-block shrink-0",
      @ring == :unseen && "story-ring",
      @ring == :seen && "story-ring story-ring--seen",
      @ring == :close && "story-ring story-ring--close",
      @class
    ]}>
      <%= if @user.avatar_path do %>
        <img
          src={Media.url(@user.avatar_path)}
          alt={"#{@user.username}'s profile picture"}
          class={[@dim, "block rounded-full bg-sunken object-cover"]}
          loading="lazy"
        />
      <% else %>
        <span
          role="img"
          aria-label={"#{@user.username}'s profile picture"}
          class={[@dim, "grid place-items-center rounded-full font-semibold text-white select-none"]}
          style={"background: #{avatar_color(@user.username)}"}
        >
          <span class={initial_size(@size)}>{String.upcase(String.first(@user.username || "?"))}</span>
        </span>
      <% end %>
    </span>
    """
  end

  defp initial_size(s) when s in ~w(xs sm), do: "text-xs"
  defp initial_size("md"), do: "text-base"
  defp initial_size("lg"), do: "text-xl"
  defp initial_size(_), do: "text-3xl sm:text-5xl"

  @palette ~w(#4f5bd5 #962fbf #d62976 #fa7e1e #2a9d8f #3a86ff #8338ec #e76f51 #2b9348 #6d597a)
  defp avatar_color(name), do: Enum.at(@palette, :erlang.phash2(name || "", length(@palette)))

  attr :user, :map, required: true
  attr :class, :any, default: "font-semibold"

  def username(assigns) do
    ~H"""
    <span class="inline-flex min-w-0 items-center gap-1">
      <span class={["truncate", @class]}>{@user.username}</span>
      <.verified :if={@user.is_verified} />
      <span
        :if={@user.account_type == "agent"}
        class="rounded bg-sunken px-1 text-[10px] font-semibold text-muted"
        title="Operated by an AI agent"
      >AI</span>
    </span>
    """
  end

  def verified(assigns) do
    ~H"""
    <svg viewBox="0 0 24 24" class="size-3.5 shrink-0 text-action" aria-label="Verified" role="img">
      <path
        fill="currentColor"
        d="M12 1.5l2.6 2 3.2-.4 1.2 3 3 1.2-.4 3.2 2 2.6-2 2.6.4 3.2-3 1.2-1.2 3-3.2-.4-2.6 2-2.6-2-3.2.4-1.2-3-3-1.2.4-3.2-2-2.6 2-2.6-.4-3.2 3-1.2 1.2-3 3.2.4z"
      />
      <path fill="#fff" d="M10.3 15.6l-3-3 1.2-1.2 1.8 1.8 4.9-4.9 1.2 1.2z" />
    </svg>
    """
  end

  ## ── Rich text ────────────────────────────────────────────────────────

  @doc "Escapes text and links #hashtags, @mentions and URLs."
  def rich(nil), do: ""

  def rich(text) do
    escaped = text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    linked =
      Regex.replace(
        ~r/(?<![\w&@\/])(#([\p{L}\p{N}_]{1,100}))|(?<![\w@\/])(@([A-Za-z0-9._]{2,30}))|(https?:\/\/[^\s<]+)/u,
        escaped,
        fn
          _, "#" <> _ = _full, tag, "", "", "" ->
            ~s(<a href="/explore/tags/#{String.downcase(tag)}" data-phx-link="redirect" data-phx-link-state="push">##{tag}</a>)

          _, "", "", "@" <> _, raw, "" ->
            name = String.trim_trailing(raw, ".")
            trailing = String.duplicate(".", String.length(raw) - String.length(name))

            ~s(<a href="/#{name}" data-phx-link="redirect" data-phx-link-state="push">@#{name}</a>#{trailing})

          url, _, _, _, _, _ ->
            ~s(<a href="#{url}" rel="nofollow noopener" target="_blank">#{url}</a>)
        end
      )

    Phoenix.HTML.raw(linked)
  end

  ## ── Media ────────────────────────────────────────────────────────────

  @doc """
  A post's media: a single image/video or a swipeable carousel, with the
  date stamp in the corner and double-tap to like.
  """
  attr :post, Post, required: true
  attr :id, :string, required: true
  attr :like_event, :string, default: "post:like"
  attr :rounded, :boolean, default: false
  attr :fit, :string, default: "cover"
  attr :autoplay, :boolean, default: false

  def post_media(assigns) do
    assigns =
      assigns
      |> assign(:count, length(assigns.post.media))
      |> assign(:aspect, aspect(assigns.post))

    ~H"""
    <div
      id={@id}
      class={["relative overflow-hidden bg-sunken select-none", @rounded && "rounded-md"]}
      phx-hook="Carousel"
      data-post-id={@post.id}
      data-like-event={@like_event}
    >
      <div
        data-track
        class="no-scrollbar flex snap-x snap-mandatory overflow-x-auto scroll-smooth"
        style={"aspect-ratio: #{@aspect}"}
        tabindex={if(@count > 1, do: "0")}
        aria-roledescription={if(@count > 1, do: "carousel")}
        aria-label={if(@count > 1, do: "#{@count} items")}
      >
        <div
          :for={{m, i} <- Enum.with_index(@post.media)}
          class="relative h-full w-full shrink-0 snap-center"
          data-slide={i}
        >
          <%= if m.kind == "video" do %>
            <video
              src={Media.url(m.path)}
              poster={Media.poster_url(m)}
              class={[
                "h-full w-full",
                @fit == "cover" && "object-cover",
                @fit == "contain" && "object-contain bg-black"
              ]}
              playsinline
              loop
              muted
              preload="metadata"
              autoplay={@autoplay}
              data-autoplay
              aria-label={m.alt_text || "Video by #{@post.user.username}"}
            />
          <% else %>
            <img
              src={Media.display_url(m)}
              alt={m.alt_text || "Photo by #{@post.user.username}"}
              class={[
                "h-full w-full",
                @fit == "cover" && "object-cover",
                @fit == "contain" && "object-contain"
              ]}
              loading="lazy"
              draggable="false"
            />
          <% end %>
          <span
            :for={tag <- Enum.filter(@post.tags, &(&1.media_id in [nil, m.id] and &1.x))}
            class="hidden"
            data-tag={tag.user.username}
          />
        </div>
      </div>

      <.date_stamp
        at={@post.display_at}
        scheduled={Post.scheduled?(@post)}
        class="absolute right-3 bottom-3"
      />

      <span
        :if={@post.kind == "reel"}
        class="pointer-events-none absolute top-3 right-3 text-white drop-shadow"
      >
        <.icon name="hero-film" class="size-5" />
      </span>

      <%= if @count > 1 do %>
        <span
          data-counter
          class="pointer-events-none absolute top-3 right-3 rounded-full bg-black/60 px-2 py-0.5 text-xs font-semibold text-white tabular-nums"
        >
          1/{@count}
        </span>
        <button
          type="button"
          data-prev
          class="absolute top-1/2 left-2 hidden size-7 -translate-y-1/2 cursor-pointer place-items-center rounded-full bg-white/85 text-black shadow sm:grid"
          aria-label="Previous"
        >
          <.icon name="hero-chevron-left-mini" class="size-5" />
        </button>
        <button
          type="button"
          data-next
          class="absolute top-1/2 right-2 hidden size-7 -translate-y-1/2 cursor-pointer place-items-center rounded-full bg-white/85 text-black shadow sm:grid"
          aria-label="Next"
        >
          <.icon name="hero-chevron-right-mini" class="size-5" />
        </button>
        <div
          class="pointer-events-none absolute bottom-3 left-1/2 flex -translate-x-1/2 gap-1"
          data-dots
        >
          <span
            :for={i <- 0..(@count - 1)}
            class={[
              "size-1.5 rounded-full bg-white shadow",
              i == 0 && "opacity-100",
              i != 0 && "opacity-50"
            ]}
          />
        </div>
      <% end %>

      <span
        :if={@post.tags != []}
        class="pointer-events-none absolute bottom-3 left-3 grid size-7 place-items-center rounded-full bg-black/60 text-white"
        title="Tagged people"
      >
        <.icon name="hero-user-mini" class="size-4" />
      </span>

      <div data-heart class="pointer-events-none absolute inset-0 hidden place-items-center">
        <svg viewBox="0 0 24 24" class="size-24 text-white drop-shadow-lg"><path
          fill="currentColor"
          d={heart_path()}
        /></svg>
      </div>
    </div>
    """
  end

  defp aspect(%Post{kind: "reel"}), do: "9 / 16"

  defp aspect(%Post{media: [%{width: w, height: h} | _]})
       when is_integer(w) and is_integer(h) and h > 0 do
    ratio = w / h

    cond do
      ratio < 0.8 -> "4 / 5"
      ratio > 1.91 -> "1.91 / 1"
      true -> "#{w} / #{h}"
    end
  end

  defp aspect(_), do: "4 / 5"

  def heart_path,
    do:
      "M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z"

  ## ── Post card (feed) ─────────────────────────────────────────────────

  attr :post, Post, required: true
  attr :id, :string, required: true
  attr :current_user, :map, default: nil

  def post_card(assigns) do
    ~H"""
    <article
      id={@id}
      class="border-b border-line pb-4 sm:pb-6"
      data-post-id={@post.id}
      aria-label={"Post by #{@post.user.username}"}
    >
      <.post_header post={@post} current_user={@current_user} />
      <.post_media post={@post} id={"#{@id}-media"} rounded />
      <.post_actions post={@post} current_user={@current_user} />
      <div class="space-y-1 px-1 text-sm">
        <.likes_line post={@post} current_user={@current_user} />
        <p :if={@post.caption && @post.caption != ""} class="rich line-clamp-3 break-words">
          <.link navigate={~p"/#{@post.user.username}"} class="mr-1 font-semibold">{@post.user.username}</.link>{rich(
            @post.caption
          )}
        </p>
        <.link :if={@post.comments_count > 0} navigate={post_path(@post)} class="block text-muted">
          View {if @post.comments_count == 1,
            do: "1 comment",
            else: "all #{count(@post.comments_count)} comments"}
        </.link>
        <form
          :if={@current_user && !@post.comments_disabled}
          id={"#{@id}-comment"}
          phx-submit="post:comment"
          class="flex items-center gap-2 pt-1"
        >
          <input type="hidden" name="post_id" value={@post.id} />
          <input
            name="body"
            placeholder="Add a comment…"
            autocomplete="off"
            maxlength="2200"
            class="min-w-0 flex-1 border-0 bg-transparent p-0 text-sm placeholder:text-muted focus:ring-0 focus:outline-none"
            aria-label="Add a comment"
          />
          <button class="text-sm font-semibold text-action">Post</button>
        </form>
      </div>
    </article>
    """
  end

  attr :post, Post, required: true
  attr :current_user, :map, default: nil
  attr :class, :any, default: "px-1 py-3"

  def post_header(assigns) do
    ~H"""
    <header class={["flex items-center gap-3", @class]}>
      <.link navigate={~p"/#{@post.user.username}"}><.avatar user={@post.user} size="sm" /></.link>
      <div class="min-w-0 flex-1 text-sm leading-tight">
        <div class="flex items-center gap-1">
          <.link navigate={~p"/#{@post.user.username}"}><.username user={@post.user} /></.link>
          <span class="text-muted" aria-hidden="true">•</span>
          <.link
            navigate={post_path(@post)}
            class="text-muted"
            title={long_datetime(@post.display_at)}
          >
            <time datetime={DateTime.to_iso8601(@post.display_at)}>{ago(@post.display_at)}</time>
          </.link>
          <span
            :if={Post.scheduled?(@post)}
            class="ml-1 rounded-full border border-stamp px-1.5 text-[11px] font-semibold text-stamp"
          >Scheduled</span>
        </div>
        <.link
          :if={@post.location}
          navigate={~p"/explore/locations/#{@post.location}"}
          class="block truncate text-xs"
        >{@post.location}</.link>
        <span
          :if={!@post.location && @post.audio_name && @post.kind == "reel"}
          class="flex items-center gap-1 truncate text-xs text-muted"
        >
          <.icon name="hero-musical-note-mini" class="size-3" />{@post.audio_name}
        </span>
      </div>
      <.link
        :if={@current_user && @current_user.id == @post.user_id}
        navigate={~p"/p/#{@post.id}/edit"}
        class="rounded-full p-1.5 text-muted hover:bg-sunken hover:text-ink"
        aria-label="Edit post"
      >
        <.icon name="hero-ellipsis-horizontal" class="size-5" />
      </.link>
      <.link
        :if={@current_user && @current_user.id != @post.user_id}
        navigate={~p"/report/post/#{@post.id}?#{%{return_to: post_path(@post)}}"}
        id={"report-post-#{@post.id}"}
        class="rounded-full p-1.5 text-muted hover:bg-sunken hover:text-ink"
        aria-label="Report post"
        title="Report post"
      >
        <.icon name="hero-flag" class="size-5" />
      </.link>
    </header>
    """
  end

  attr :post, Post, required: true
  attr :current_user, :map, default: nil

  def post_actions(assigns) do
    ~H"""
    <div class="flex items-center gap-1 py-1.5 text-ink">
      <%= if @current_user do %>
        <button
          type="button"
          phx-click={if(@post.liked_by_viewer, do: "post:unlike", else: "post:like")}
          phx-value-id={@post.id}
          class={[
            "rounded-full p-2 transition-transform active:scale-90",
            @post.liked_by_viewer && "text-heart"
          ]}
          aria-label={if(@post.liked_by_viewer, do: "Unlike", else: "Like")}
          aria-pressed={to_string(@post.liked_by_viewer)}
        >
          <svg :if={@post.liked_by_viewer} viewBox="0 0 24 24" class="size-6"><path
            fill="currentColor"
            d={heart_path()}
          /></svg>
          <.icon :if={!@post.liked_by_viewer} name="hero-heart" class="size-6" />
        </button>
        <.link
          :if={!@post.comments_disabled}
          navigate={post_path(@post)}
          class="rounded-full p-2"
          aria-label="Comment"
        >
          <.icon name="hero-chat-bubble-oval-left" class="size-6" />
        </.link>
        <button
          type="button"
          phx-click="post:share"
          phx-value-id={@post.id}
          class="rounded-full p-2"
          aria-label="Share"
        >
          <.icon name="hero-paper-airplane" class="size-6 -rotate-12" />
        </button>
        <div class="flex-1" />
        <button
          type="button"
          phx-click={if(@post.saved_by_viewer, do: "post:unsave", else: "post:save")}
          phx-value-id={@post.id}
          class="rounded-full p-2"
          aria-label={if(@post.saved_by_viewer, do: "Remove from saved", else: "Save")}
          aria-pressed={to_string(@post.saved_by_viewer)}
        >
          <.icon
            name={if(@post.saved_by_viewer, do: "hero-bookmark-solid", else: "hero-bookmark")}
            class="size-6"
          />
        </button>
      <% else %>
        <.link navigate={~p"/accounts/login"} class="rounded-full p-2" aria-label="Log in to like"><.icon
          name="hero-heart"
          class="size-6"
        /></.link>
        <.link navigate={post_path(@post)} class="rounded-full p-2" aria-label="Comments"><.icon
          name="hero-chat-bubble-oval-left"
          class="size-6"
        /></.link>
      <% end %>
    </div>
    """
  end

  attr :post, Post, required: true
  attr :current_user, :map, default: nil

  def likes_line(assigns) do
    assigns =
      assign(
        assigns,
        :owner?,
        assigns.current_user && assigns.current_user.id == assigns.post.user_id
      )

    ~H"""
    <p :if={@post.likes_count > 0 or @post.kind == "reel"} class="font-semibold">
      <%= cond do %>
        <% @post.hide_like_count and !@owner? -> %>
          Liked by others
        <% @post.kind == "reel" and @post.views_count > 0 -> %>
          {pluralize(@post.views_count, "play", "plays")}<span :if={@post.likes_count > 0}> · {pluralize(
            @post.likes_count,
            "like",
            "likes"
          )}</span>
        <% @post.likes_count > 0 -> %>
          {pluralize(@post.likes_count, "like", "likes")}
        <% true -> %>
      <% end %>
    </p>
    """
  end

  def post_path(%Post{kind: "reel", id: id}), do: ~p"/reel/#{id}"
  def post_path(%Post{id: id}), do: ~p"/p/#{id}"

  ## ── Grid tile ────────────────────────────────────────────────────────

  attr :post, Post, required: true
  attr :id, :string, required: true
  attr :show_stamp, :boolean, default: true

  def grid_tile(assigns) do
    assigns = assign(assigns, :first, List.first(assigns.post.media))

    ~H"""
    <.link
      id={@id}
      navigate={post_path(@post)}
      class="group relative block aspect-[3/4] overflow-hidden bg-sunken"
      aria-label={tile_label(@post)}
    >
      <%= cond do %>
        <% is_nil(@first) -> %>
        <% @first.kind == "video" and is_nil(@first.thumb_path) -> %>
          <video
            src={Media.url(@first.path) <> "#t=0.5"}
            class="h-full w-full object-cover"
            muted
            playsinline
            preload="metadata"
          />
        <% true -> %>
          <img
            src={Media.thumb_url(@first)}
            alt={@first.alt_text || ""}
            class="h-full w-full object-cover"
            loading="lazy"
          />
      <% end %>
      <span class="pointer-events-none absolute top-2 right-2 text-white drop-shadow">
        <.icon :if={@post.kind == "carousel"} name="hero-square-2-stack-solid" class="size-5" />
        <.icon :if={@post.kind == "reel"} name="hero-film-solid" class="size-5" />
      </span>
      <span
        :if={@post.pinned_at}
        class="pointer-events-none absolute top-2 left-2 text-white drop-shadow"
        title="Pinned"
      >
        <.icon name="hero-bookmark-solid" class="size-4" />
      </span>
      <.date_stamp
        :if={@show_stamp}
        at={@post.display_at}
        scheduled={Post.scheduled?(@post)}
        class="absolute right-2 bottom-2 !text-[0.62rem]"
      />
      <span class="pointer-events-none absolute inset-0 hidden place-items-center gap-4 bg-black/35 text-sm font-bold text-white group-hover:flex group-focus-visible:flex">
        <span :if={!@post.hide_like_count} class="flex items-center gap-1"><.icon
          name="hero-heart-solid"
          class="size-5"
        />{count(@post.likes_count)}</span>
        <span class="flex items-center gap-1"><.icon
          name="hero-chat-bubble-oval-left-solid"
          class="size-5"
        />{count(@post.comments_count)}</span>
      </span>
    </.link>
    """
  end

  defp tile_label(post) do
    kind = %{"reel" => "Reel", "carousel" => "Carousel", "photo" => "Photo"}[post.kind]
    "#{kind} by #{post.user.username}, #{long_date(post.display_at)}"
  end

  ## ── Modal ────────────────────────────────────────────────────────────

  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :on_cancel, JS, default: %JS{}
  attr :title, :string, default: nil
  attr :width, :string, default: "max-w-md"
  slot :inner_block, required: true

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class="relative z-50 hidden"
    >
      <div id={"#{@id}-bg"} class="fixed inset-0 bg-black/60 transition-opacity" aria-hidden="true" />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-labelledby={"#{@id}-title"}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-end justify-center sm:items-center sm:p-4">
          <.focus_wrap
            id={"#{@id}-container"}
            phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
            phx-key="escape"
            phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
            class={[
              "relative w-full overflow-hidden rounded-t-2xl bg-surface shadow-2xl sm:rounded-2xl",
              @width
            ]}
          >
            <div class="flex items-center border-b border-line px-4 py-3">
              <h2 id={"#{@id}-title"} class="flex-1 text-center text-base font-bold">{@title}</h2>
              <button
                phx-click={JS.exec("data-cancel", to: "##{@id}")}
                type="button"
                class="absolute right-3 cursor-pointer rounded-full p-1 hover:bg-sunken"
                aria-label="Close"
              >
                <.icon name="hero-x-mark" class="size-5" />
              </button>
            </div>
            <div id={"#{@id}-content"}>{render_slot(@inner_block)}</div>
          </.focus_wrap>
        </div>
      </div>
    </div>
    """
  end

  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      time: 200,
      transition: {"transition-all ease-out duration-200", "opacity-0", "opacity-100"}
    )
    |> JS.show(
      to: "##{id}-container",
      time: 200,
      transition:
        {"transition-all ease-out duration-200", "opacity-0 translate-y-4 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
    |> JS.add_class("overflow-hidden", to: "body")
    |> JS.focus_first(to: "##{id}-content")
  end

  def hide_modal(js \\ %JS{}, id) do
    js
    |> JS.hide(
      to: "##{id}-bg",
      time: 150,
      transition: {"transition-all ease-in duration-150", "opacity-100", "opacity-0"}
    )
    |> JS.hide(
      to: "##{id}-container",
      time: 150,
      transition:
        {"transition-all ease-in duration-150", "opacity-100", "opacity-0 translate-y-4"}
    )
    |> JS.hide(to: "##{id}", transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: "body")
    |> JS.pop_focus()
  end

  ## ── Misc ─────────────────────────────────────────────────────────────

  attr :icon, :string, required: true
  attr :title, :string, required: true
  slot :inner_block

  def empty_state(assigns) do
    ~H"""
    <div class="flex flex-col items-center px-6 py-16 text-center">
      <span class="grid size-16 place-items-center rounded-full ring-2 ring-ink">
        <.icon name={@icon} class="size-8" />
      </span>
      <h2 class="mt-4 text-xl font-extrabold">{@title}</h2>
      <div class="mt-2 max-w-sm text-sm text-muted">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  attr :user, :map, required: true
  attr :status, :atom, required: true
  attr :size, :string, default: "md"
  attr :class, :any, default: nil

  def follow_button(assigns) do
    ~H"""
    <%= case @status do %>
      <% :self -> %>
      <% :following -> %>
        <.button size={@size} phx-click="unfollow" phx-value-username={@user.username} class={@class}>Following</.button>
      <% :requested -> %>
        <.button size={@size} phx-click="unfollow" phx-value-username={@user.username} class={@class}>Requested</.button>
      <% _ -> %>
        <.button
          size={@size}
          variant="primary"
          phx-click="follow"
          phx-value-username={@user.username}
          class={@class}
        >Follow</.button>
    <% end %>
    """
  end
end
