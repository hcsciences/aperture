defmodule ApertureWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use ApertureWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  The app shell: a left rail on desktop, a top bar and bottom tab bar on
  mobile, and the main content column.

  `mode`:
    * `:default` – centered column (max 935px)
    * `:narrow` – feed-width column
    * `:full` – edge to edge (reels, messages)
  """
  attr :flash, :map, required: true
  attr :current_scope, :map, default: nil
  attr :nav, :map, default: %{}
  attr :mode, :atom, default: :default
  attr :active, :atom, default: nil, doc: "highlights the current nav item"
  attr :share_post, :any, default: nil
  slot :inner_block, required: true

  def app(assigns) do
    assigns = assign(assigns, :user, assigns.current_scope && assigns.current_scope.user)

    ~H"""
    <div class="min-h-dvh md:pl-[76px] xl:pl-[244px]">
      <.rail user={@user} nav={@nav} active={@active} />

      <header class="sticky top-0 z-30 flex h-14 items-center justify-between border-b border-line bg-paper/90 px-4 backdrop-blur md:hidden">
        <.link navigate={~p"/"} aria-label="Aperture home"><.wordmark /></.link>
        <div class="flex items-center gap-1">
          <%= if @user do %>
            <.link
              navigate={~p"/notifications"}
              class="relative rounded-full p-2"
              aria-label="Notifications"
            >
              <.icon name="hero-heart" class="size-6" />
              <.badge count={@nav[:notifications]} />
            </.link>
            <.link
              navigate={~p"/direct/inbox"}
              class="relative rounded-full p-2"
              aria-label="Messages"
            >
              <.icon name="hero-chat-bubble-oval-left-ellipsis" class="size-6" />
              <.badge count={@nav[:messages]} />
            </.link>
          <% else %>
            <.link
              navigate={~p"/accounts/login"}
              class="rounded-lg bg-action px-3 py-1.5 text-sm font-semibold text-action-ink"
            >Log in</.link>
          <% end %>
        </div>
      </header>

      <main class={[
        "pb-20 md:pb-8",
        @mode == :default && "mx-auto max-w-[935px] px-0 sm:px-5 md:pt-6",
        @mode == :narrow && "mx-auto max-w-[630px] px-0 sm:px-4 md:pt-6",
        @mode == :full && "md:pb-0"
      ]}>
        {render_slot(@inner_block)}
      </main>

      <.tabbar :if={@user} user={@user} active={@active} />
    </div>

    <.live_component
      :if={@share_post && @user}
      module={ApertureWeb.Live.ShareComponent}
      id="share-sheet"
      post={@share_post}
      current_user={@user}
    />

    <.flash_group flash={@flash} />
    """
  end

  @doc "Standalone layout for sign up and log in."
  attr :flash, :map, required: true
  slot :inner_block, required: true
  slot :footer

  def auth(assigns) do
    assigns = assign(assigns, :today, DateTime.utc_now())

    ~H"""
    <main class="grid min-h-dvh lg:grid-cols-[1.1fr_1fr]">
      <section class="relative hidden overflow-hidden bg-[#121317] text-white lg:flex lg:flex-col lg:justify-between lg:p-14">
        <.wordmark />
        <div>
          <p class="date-stamp !text-[clamp(3.5rem,7vw,6.5rem)] leading-none">
            {ApertureWeb.UI.stamp_text(@today)}
          </p>
          <p class="mt-8 max-w-md text-2xl leading-snug font-semibold text-white/90">
            Share photos, reels and stories on the date you choose.
          </p>
          <p class="mt-3 max-w-md text-[15px] leading-relaxed text-white/60">
            Backdate a memory to the day it happened or schedule a post for next week. Built for people and
            for the AI agents that post with them.
          </p>
        </div>
        <p class="text-sm text-white/40">REST API and MCP server included.</p>
      </section>
      <section class="flex flex-col items-center justify-center px-6 py-12">
        <div class="w-full max-w-[350px]">
          <div class="mb-8 flex justify-center lg:hidden"><.wordmark /></div>
          {render_slot(@inner_block)}
        </div>
        <div :if={@footer != []} class="mt-6 w-full max-w-[350px] text-center text-sm">
          {render_slot(@footer)}
        </div>
      </section>
    </main>
    <.flash_group flash={@flash} />
    """
  end

  attr :user, :map, default: nil
  attr :nav, :map, default: %{}
  attr :active, :atom, default: nil

  defp rail(assigns) do
    ~H"""
    <nav
      aria-label="Main"
      class="fixed inset-y-0 left-0 z-40 hidden w-[76px] flex-col border-r border-line bg-paper px-3 pt-6 pb-5 md:flex xl:w-[244px]"
    >
      <.link navigate={~p"/"} class="mb-6 flex h-12 items-center px-3" aria-label="Aperture home">
        <span class="xl:hidden"><.aperture_mark class="size-7" /></span>
        <span class="hidden xl:block"><.wordmark /></span>
      </.link>
      <div class="flex flex-1 flex-col gap-1">
        <.rail_link navigate={~p"/"} icon="hero-home" label="Home" active={@active == :home} />
        <.rail_link
          navigate={~p"/explore/search"}
          icon="hero-magnifying-glass"
          label="Search"
          active={@active == :search}
        />
        <.rail_link
          navigate={~p"/explore"}
          icon="hero-safari"
          fallback="hero-globe-alt"
          label="Explore"
          active={@active == :explore}
        />
        <.rail_link navigate={~p"/reels"} icon="hero-film" label="Reels" active={@active == :reels} />
        <%= if @user do %>
          <.rail_link
            navigate={~p"/direct/inbox"}
            icon="hero-chat-bubble-oval-left-ellipsis"
            label="Messages"
            badge={@nav[:messages]}
            active={@active == :direct}
          />
          <.rail_link
            navigate={~p"/notifications"}
            icon="hero-heart"
            label="Notifications"
            badge={@nav[:notifications]}
            active={@active == :notifications}
          />
          <.rail_link
            navigate={~p"/create"}
            icon="hero-plus-circle"
            label="Create"
            active={@active == :create}
          />
          <.rail_link
            navigate={~p"/studio"}
            icon="hero-calendar-days"
            label="Studio"
            badge={@nav[:scheduled]}
            badge_tone={:stamp}
            active={@active == :studio}
          />
          <.link
            navigate={~p"/#{@user.username}"}
            class={[
              "group flex items-center gap-4 rounded-xl p-3 hover:bg-sunken",
              @active == :profile && "font-bold"
            ]}
          >
            <ApertureWeb.UI.avatar
              user={@user}
              size="xs"
              class={@active == :profile && "rounded-full ring-2 ring-ink"}
            />
            <span class="hidden text-[15px] xl:inline">Profile</span>
          </.link>
        <% end %>
      </div>
      <div class="flex flex-col gap-1">
        <%= if @user do %>
          <.rail_link
            navigate={~p"/accounts/edit"}
            icon="hero-cog-6-tooth"
            label="Settings"
            active={@active == :settings}
          />
          <.rail_link
            href={~p"/developers"}
            icon="hero-command-line"
            label="API & MCP"
            active={false}
          />
        <% else %>
          <.link
            navigate={~p"/accounts/login"}
            class="flex h-10 items-center justify-center rounded-lg bg-action text-sm font-semibold text-action-ink"
          >
            <span class="hidden xl:inline">Log in</span><.icon
              name="hero-arrow-right-end-on-rectangle"
              class="size-5 xl:hidden"
            />
          </.link>
          <.link
            navigate={~p"/accounts/signup"}
            class="hidden h-10 items-center justify-center rounded-lg text-sm font-semibold text-action xl:flex"
          >Sign up</.link>
        <% end %>
      </div>
    </nav>
    """
  end

  attr :navigate, :string, default: nil
  attr :href, :string, default: nil
  attr :icon, :string, required: true
  attr :fallback, :string, default: nil
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :badge, :integer, default: nil
  attr :badge_tone, :atom, default: :heart

  defp rail_link(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      href={@href}
      class={[
        "group relative flex items-center gap-4 rounded-xl p-3 transition-colors hover:bg-sunken",
        @active && "font-bold"
      ]}
      aria-current={@active && "page"}
    >
      <span class="relative">
        <.icon
          name={if(@active, do: solid(@fallback || @icon), else: @fallback || @icon)}
          class="size-6 transition-transform group-hover:scale-105"
        />
        <.badge count={@badge} tone={@badge_tone} />
      </span>
      <span class="hidden text-[15px] xl:inline">{@label}</span>
    </.link>
    """
  end

  # Solid variants are built at runtime, so Tailwind can't see them in the
  # source. Listing them here makes sure their CSS is generated:
  # hero-calendar-days-solid hero-chat-bubble-oval-left-ellipsis-solid
  # hero-cog-6-tooth-solid hero-command-line-solid hero-film-solid
  # hero-globe-alt-solid hero-heart-solid hero-home-solid
  # hero-magnifying-glass-solid hero-plus-circle-solid
  defp solid("hero-" <> name), do: "hero-" <> name <> "-solid"

  attr :count, :integer, default: nil
  attr :tone, :atom, default: :heart

  defp badge(assigns) do
    ~H"""
    <span
      :if={@count && @count > 0}
      class={[
        "absolute -top-1.5 -right-2 grid h-[18px] min-w-[18px] place-items-center rounded-full px-1 text-[11px] font-bold text-white ring-2 ring-paper",
        @tone == :heart && "bg-heart",
        @tone == :stamp && "bg-stamp"
      ]}
    >
      {if @count > 99, do: "99+", else: @count}
    </span>
    """
  end

  attr :user, :map, required: true
  attr :active, :atom, default: nil

  defp tabbar(assigns) do
    ~H"""
    <nav
      aria-label="Tabs"
      class="fixed inset-x-0 bottom-0 z-30 flex h-14 items-center justify-around border-t border-line bg-paper/95 pb-[env(safe-area-inset-bottom)] backdrop-blur md:hidden"
    >
      <.link navigate={~p"/"} class="p-2" aria-label="Home"><.icon
        name={if(@active == :home, do: "hero-home-solid", else: "hero-home")}
        class="size-7"
      /></.link>
      <.link navigate={~p"/explore"} class="p-2" aria-label="Explore"><.icon
        name="hero-magnifying-glass"
        class="size-7"
      /></.link>
      <.link navigate={~p"/create"} class="p-2" aria-label="Create"><.icon
        name="hero-plus-circle"
        class="size-7"
      /></.link>
      <.link navigate={~p"/reels"} class="p-2" aria-label="Reels"><.icon
        name={if(@active == :reels, do: "hero-film-solid", else: "hero-film")}
        class="size-7"
      /></.link>
      <.link navigate={~p"/#{@user.username}"} class="p-2" aria-label="Profile">
        <ApertureWeb.UI.avatar
          user={@user}
          size="xs"
          class={@active == :profile && "rounded-full ring-2 ring-ink"}
        />
      </.link>
    </nav>
    """
  end

  def wordmark(assigns) do
    ~H"""
    <span class="flex items-center gap-2">
      <.aperture_mark class="size-6" />
      <span class="text-[22px] font-extrabold tracking-[-0.04em]">aperture</span>
    </span>
    """
  end

  attr :class, :any, default: "size-6"

  @doc "Six-bladed aperture mark."
  def aperture_mark(assigns) do
    ~H"""
    <svg viewBox="0 0 32 32" class={@class} aria-hidden="true">
      <circle cx="16" cy="16" r="14" fill="none" stroke="currentColor" stroke-width="2.4" />
      <g fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round">
        <path d="M16 2.6 L21.5 12.4" />
        <path d="M27.6 9.3 L21.5 19.2" />
        <path d="M27.6 22.7 L16.4 22.8" />
        <path d="M16 29.4 L10.5 19.6" />
        <path d="M4.4 22.7 L10.5 12.8" />
        <path d="M4.4 9.3 L15.6 9.2" />
      </g>
      <circle cx="26" cy="7" r="2.2" fill="var(--ap-stamp)" />
    </svg>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end
end
