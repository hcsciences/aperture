defmodule ApertureWeb.SettingsLive do
  @moduledoc "Account settings: profile, privacy, close friends, blocked accounts and API tokens."
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Media, Social}
  alias Aperture.Accounts.ApiToken

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:new_token, nil)
     |> assign(:friend_query, "")
     |> assign(:friend_results, [])
     |> allow_upload(:avatar,
       accept: ~w(.jpg .jpeg .png .webp .heic),
       max_entries: 1,
       max_file_size: Media.max_image_bytes(),
       auto_upload: true,
       progress: &handle_progress/3
     )}
  end

  @impl true
  def handle_params(_params, _uri, socket),
    do: {:noreply, load(socket, socket.assigns.live_action)}

  defp me(socket), do: socket.assigns.current_scope.user

  defp load(socket, :profile) do
    assign(socket,
      page_title: "Edit profile",
      form: to_form(Accounts.change_user_profile(me(socket)))
    )
  end

  defp load(socket, :privacy) do
    assign(socket, page_title: "Privacy", form: to_form(Accounts.change_user_profile(me(socket))))
  end

  defp load(socket, :close_friends) do
    assign(socket, page_title: "Close Friends", friends: Social.list_close_friends(me(socket)))
  end

  defp load(socket, :blocked),
    do: assign(socket, page_title: "Blocked accounts", blocked: Social.list_blocked(me(socket)))

  defp load(socket, :api_tokens) do
    assign(socket,
      page_title: "API tokens",
      tokens: Accounts.list_api_tokens(me(socket)),
      activity_for: nil,
      activity: [],
      token_form:
        to_form(
          %{
            "name" => "",
            "scopes" => ["content:read", "content:write"],
            "expires_in_days" => to_string(ApiToken.default_lifetime())
          },
          as: :token
        )
    )
  end

  ## Avatar

  defp handle_progress(:avatar, entry, socket) do
    if entry.done? do
      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Accounts.update_user_avatar(me(socket), {:file, path})}
        end)

      case result do
        {:ok, user} ->
          {:noreply, socket |> put_user(user) |> put_flash(:info, "Profile photo updated.")}

        {:error, reason} ->
          {:noreply, put_flash(socket, :error, "Couldn't use that photo: #{inspect(reason)}")}
      end
    else
      {:noreply, socket}
    end
  end

  defp put_user(socket, user),
    do: assign(socket, :current_scope, %{socket.assigns.current_scope | user: user})

  ## Events

  @impl true
  def handle_event("validate", %{"user" => params}, socket) do
    form =
      me(socket)
      |> Accounts.change_user_profile(params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("validate", _, socket), do: {:noreply, socket}

  def handle_event("save", %{"user" => params}, socket) do
    case Accounts.update_user_profile(me(socket), params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> put_user(user)
         |> put_flash(:info, "Saved.")
         |> load(socket.assigns.live_action)}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("remove_avatar", _, socket) do
    {:ok, user} = Accounts.remove_user_avatar(me(socket))
    {:noreply, socket |> put_user(user) |> put_flash(:info, "Profile photo removed.")}
  end

  def handle_event("friend_search", %{"q" => q}, socket) do
    results =
      if String.trim(q) == "",
        do: [],
        else: q |> Accounts.search_users(10) |> Enum.reject(&(&1.id == me(socket).id))

    {:noreply, assign(socket, friend_query: q, friend_results: results)}
  end

  def handle_event("add_friend", %{"id" => id}, socket) do
    Social.add_close_friend(me(socket), Accounts.get_user!(id))
    {:noreply, load(socket, :close_friends)}
  end

  def handle_event("remove_friend", %{"id" => id}, socket) do
    Social.remove_close_friend(me(socket), Accounts.get_user!(id))
    {:noreply, load(socket, :close_friends)}
  end

  def handle_event("unblock", %{"id" => id}, socket) do
    Social.unblock(me(socket), Accounts.get_user!(id))
    {:noreply, socket |> put_flash(:info, "Unblocked.") |> load(:blocked)}
  end

  def handle_event("create_token", %{"token" => params}, socket) do
    user = me(socket)

    if Accounts.sudo_mode?(user, -10) do
      attrs = %{
        "name" => params["name"],
        "scopes" => List.wrap(params["scopes"]) |> Enum.reject(&(&1 == "")),
        "expires_in_days" => params["expires_in_days"]
      }

      case Accounts.create_api_token(user, attrs) do
        {:ok, token} ->
          Aperture.Audit.security(user, "token_created",
            target_type: "api_token",
            target_id: token.id,
            metadata: %{name: token.name, scopes: token.scopes}
          )

          {:noreply, socket |> assign(:new_token, token) |> load(:api_tokens)}

        {:error, cs} ->
          {:noreply, assign(socket, :token_form, to_form(cs, as: :token))}
      end
    else
      {:noreply,
       socket
       |> put_flash(:error, "Confirm your password to create a token.")
       |> redirect(to: ~p"/accounts/login")}
    end
  end

  def handle_event("token_activity", %{"id" => id}, socket) do
    id = String.to_integer(id)

    if socket.assigns.activity_for == id do
      {:noreply, assign(socket, activity_for: nil, activity: [])}
    else
      {:noreply,
       assign(socket,
         activity_for: id,
         activity: Aperture.Audit.list_for_token(me(socket), id, 100)
       )}
    end
  end

  def handle_event("revoke_token", %{"id" => id}, socket) do
    with {:ok, token} <- Accounts.revoke_api_token(me(socket), id) do
      Aperture.Audit.security(me(socket), "token_revoked",
        target_type: "api_token",
        target_id: token.id,
        metadata: %{name: token.name}
      )
    end

    {:noreply,
     socket
     |> put_flash(:info, "Token revoked. Agents using it can no longer connect.")
     |> load(:api_tokens)}
  end

  def handle_event("dismiss_token", _, socket), do: {:noreply, assign(socket, :new_token, nil)}

  ## Render

  attr :current, :atom, required: true
  attr :admin, :boolean, default: false

  @doc "The settings navigation, shared with the security and admin pages."
  def menu(assigns) do
    ~H"""
    <nav
      class="no-scrollbar -mx-4 flex gap-1 overflow-x-auto px-4 pb-1 text-sm font-semibold md:mx-0 md:flex-col md:px-0"
      aria-label="Settings"
    >
      <.link
        :for={{key, label, icon, path} <- menu_items(@admin)}
        navigate={path}
        class={[
          "flex shrink-0 items-center gap-3 rounded-lg px-3 py-2.5",
          @current == key && "bg-sunken",
          @current != key && "text-muted hover:bg-sunken hover:text-ink"
        ]}
        aria-current={@current == key && "page"}
      >
        <.icon name={icon} class="size-5" />{label}
      </.link>
    </nav>
    """
  end

  defp menu_items(admin?) do
    base = [
      {:profile, "Edit profile", "hero-user-circle", ~p"/accounts/edit"},
      {:privacy, "Privacy", "hero-lock-closed", ~p"/accounts/privacy"},
      {:close_friends, "Close Friends", "hero-star", ~p"/accounts/close-friends"},
      {:blocked, "Blocked", "hero-no-symbol", ~p"/accounts/blocked"},
      {:api_tokens, "API and agents", "hero-command-line", ~p"/accounts/api-tokens"},
      {:security, "Login and security", "hero-shield-check", ~p"/accounts/security"}
    ]

    if admin?, do: base ++ [{:admin, "Server admin", "hero-server-stack", ~p"/admin"}], else: base
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:settings}>
      <div class="grid gap-6 px-4 pt-4 sm:px-0 md:grid-cols-[220px_1fr]">
        <div>
          <h1 class="mb-3 text-xl font-bold tracking-tight">Settings</h1>
          <.menu current={@live_action} admin={Aperture.Accounts.User.admin?(@current_scope.user)} />
        </div>
        <div class="min-w-0 max-w-xl">
          <%= case @live_action do %>
            <% :profile -> %>
              <.edit_profile form={@form} user={@current_scope.user} uploads={@uploads} />
            <% :privacy -> %>
              <.privacy form={@form} />
            <% :close_friends -> %>
              <.close_friends friends={@friends} query={@friend_query} results={@friend_results} />
            <% :blocked -> %>
              <.blocked blocked={@blocked} />
            <% :api_tokens -> %>
              <.api_tokens
                tokens={@tokens}
                form={@token_form}
                new_token={@new_token}
                activity_for={@activity_for}
                activity={@activity}
              />
          <% end %>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp edit_profile(assigns) do
    ~H"""
    <h2 class="text-lg font-semibold">Edit profile</h2>
    <div class="mt-4 flex items-center gap-4 rounded-xl bg-surface p-4 ring-1 ring-line">
      <.avatar user={@user} size="lg" />
      <div class="min-w-0 flex-1">
        <p class="font-semibold">{@user.username}</p>
        <p class="truncate text-sm text-muted">{@user.name}</p>
      </div>
      <form id="avatar-form" phx-change="validate" class="flex items-center gap-2">
        <label
          for={@uploads.avatar.ref}
          class="cursor-pointer rounded-lg bg-action px-3 py-1.5 text-sm font-semibold text-action-ink hover:opacity-90"
        >
          {if @uploads.avatar.entries != [], do: "Uploading…", else: "Change photo"}
        </label>
        <.live_file_input upload={@uploads.avatar} class="sr-only" />
        <button
          :if={@user.avatar_path}
          type="button"
          phx-click="remove_avatar"
          class="cursor-pointer text-sm font-semibold text-muted hover:text-heart"
        >Remove</button>
      </form>
    </div>
    <p :for={err <- upload_errors(@uploads.avatar)} class="mt-2 text-sm text-heart">
      {upload_error(err)}
    </p>

    <.form for={@form} id="profile-form" phx-change="validate" phx-submit="save" class="mt-6">
      <.input field={@form[:name]} label="Name" maxlength="64" />
      <.input field={@form[:username]} label="Username" autocapitalize="none" maxlength="30" />
      <.input field={@form[:pronouns]} label="Pronouns" maxlength="32" />
      <.input field={@form[:website]} type="url" label="Website" placeholder="https://" />
      <.input field={@form[:bio]} type="textarea" label="Bio" maxlength="150" rows="3" />
      <.input
        field={@form[:account_type]}
        type="select"
        label="Account type"
        options={[
          {"Personal", "personal"},
          {"Creator", "creator"},
          {"Business", "business"},
          {"AI agent", "agent"}
        ]}
        hint="AI agent accounts show a label on their profile so people know who they're talking to."
      />
      <.button variant="primary" phx-disable-with="Saving…">Save</.button>
    </.form>
    """
  end

  defp privacy(assigns) do
    ~H"""
    <h2 class="text-lg font-semibold">Privacy</h2>
    <.form
      for={@form}
      id="privacy-form"
      phx-submit="save"
      phx-change="save"
      class="mt-4 space-y-2 rounded-xl bg-surface p-4 ring-1 ring-line"
    >
      <.input
        field={@form[:is_private]}
        type="checkbox"
        label="Private account"
        hint="Only people you approve can see your posts, reels and stories. Going public approves pending requests."
      />
      <.input
        field={@form[:hide_like_counts]}
        type="checkbox"
        label="Hide like counts on my new posts"
        hint="You'll still see the counts on your own posts."
      />
    </.form>
    """
  end

  defp close_friends(assigns) do
    ~H"""
    <h2 class="text-lg font-semibold">Close Friends</h2>
    <p class="mt-1 text-sm text-muted">
      Only the people on this list can see stories you share to Close Friends. Nobody is told when you add or remove them.
    </p>
    <form id="friend-search" phx-change="friend_search" phx-submit="friend_search" class="mt-4">
      <input
        name="q"
        value={@query}
        placeholder="Search people"
        autocomplete="off"
        phx-debounce="200"
        class="block w-full rounded-lg border-0 bg-sunken px-3 py-2 text-sm ring-1 ring-line focus:ring-2 focus:ring-action focus:outline-none"
        aria-label="Search people"
      />
    </form>
    <ul :if={@results != []} class="mt-2 rounded-xl ring-1 ring-line">
      <li :for={u <- @results} class="flex items-center gap-3 px-3 py-2">
        <.avatar user={u} size="sm" />
        <span class="flex-1 text-sm"><.username user={u} /></span>
        <.button
          :if={!Enum.any?(@friends, &(&1.id == u.id))}
          size="sm"
          variant="primary"
          phx-click="add_friend"
          phx-value-id={u.id}
        >Add</.button>
        <span :if={Enum.any?(@friends, &(&1.id == u.id))} class="text-xs font-semibold text-muted">On your list</span>
      </li>
    </ul>
    <h3 class="mt-6 mb-2 text-sm font-semibold">{pluralize(length(@friends), "person", "people")}</h3>
    <ul class="divide-y divide-line">
      <li :for={u <- @friends} class="flex items-center gap-3 py-2">
        <span class="story-ring story-ring--close rounded-full p-0.5"><.avatar user={u} size="sm" /></span>
        <span class="flex-1 text-sm"><.username user={u} /><span class="block text-muted">{u.name}</span></span>
        <.button size="sm" phx-click="remove_friend" phx-value-id={u.id}>Remove</.button>
      </li>
    </ul>
    """
  end

  defp blocked(assigns) do
    ~H"""
    <h2 class="text-lg font-semibold">Blocked accounts</h2>
    <p class="mt-1 text-sm text-muted">
      Blocked accounts can't find your profile, posts or stories, and can't message you.
    </p>
    <ul class="mt-4 divide-y divide-line">
      <li :for={u <- @blocked} class="flex items-center gap-3 py-2">
        <.avatar user={u} size="sm" />
        <span class="flex-1 text-sm"><.username user={u} /></span>
        <.button size="sm" phx-click="unblock" phx-value-id={u.id}>Unblock</.button>
      </li>
      <li :if={@blocked == []} class="py-8 text-center text-sm text-muted">
        You haven't blocked anyone.
      </li>
    </ul>
    """
  end

  defp api_tokens(assigns) do
    assigns = assign(assigns, :base, ApertureWeb.Endpoint.url())

    ~H"""
    <h2 class="text-lg font-semibold">API and agents</h2>
    <p class="mt-1 text-sm text-muted">
      Tokens let AI agents and scripts act as you through the REST API or the MCP server.
      Treat them like passwords. <.link navigate={~p"/developers"} class="font-semibold text-action">Read the developer guide</.link>.
    </p>

    <div :if={@new_token} id="new-token" class="mt-4 rounded-xl bg-ok/10 p-4 ring-1 ring-ok/40">
      <p class="font-semibold">Copy your new token now. You won't see it again.</p>
      <div class="mt-2 flex items-center gap-2">
        <code
          id="token-value"
          class="min-w-0 flex-1 truncate rounded-md bg-surface px-3 py-2 font-mono text-sm ring-1 ring-line"
        >{@new_token.plaintext}</code>
        <.button size="sm" id="copy-token" phx-hook="Copy" data-copy={@new_token.plaintext}>Copy</.button>
      </div>
      <p class="mt-3 text-sm font-semibold">Connect Claude Code:</p>
      <code
        id="mcp-command"
        class="mt-1 block rounded-md bg-surface px-3 py-2 font-mono text-xs break-all ring-1 ring-line"
        phx-no-curly-interpolation
      >claude mcp add --transport http aperture {@base}/mcp --header "Authorization: Bearer {@new_token.plaintext}"</code>
      <button
        type="button"
        phx-click="dismiss_token"
        class="mt-3 cursor-pointer text-sm font-semibold text-muted"
      >I've saved it</button>
    </div>

    <.form
      for={@form}
      id="token-form"
      phx-submit="create_token"
      class="mt-6 rounded-xl bg-surface p-4 ring-1 ring-line"
    >
      <.input
        field={@form[:name]}
        label="Token name"
        placeholder="e.g. Claude scheduling agent"
        required
        maxlength="60"
      />
      <fieldset class="mb-4">
        <legend class="mb-2 text-sm font-semibold">What can it do?</legend>
        <p class="mb-3 text-xs text-muted">
          Give each agent only what it needs. Text other people write can try to trick an agent,
          so leave messages and account changes off unless the agent really needs them.
        </p>
        <input type="hidden" name="token[scopes][]" value="" />
        <label
          :for={{scope, desc} <- ApiToken.scope_descriptions()}
          class="flex cursor-pointer items-start gap-3 rounded-lg px-2 py-2 hover:bg-sunken"
        >
          <input
            type="checkbox"
            name="token[scopes][]"
            value={scope}
            id={"scope-#{String.replace(scope, ":", "-")}"}
            checked={scope in List.wrap(@form[:scopes].value)}
            class="mt-0.5 size-4 rounded accent-current"
          />
          <span class="text-sm">
            <code class="font-mono text-xs font-semibold">{scope}</code>
            <span class="block text-muted">{desc}</span>
          </span>
        </label>
        <p
          :for={msg <- Enum.map(@form[:scopes].errors, &translate_error/1)}
          class="mt-1 text-sm text-danger"
        >
          {msg}
        </p>
      </fieldset>
      <.input
        field={@form[:expires_in_days]}
        type="select"
        label="Expires after"
        options={for d <- ApiToken.lifetimes(), do: {lifetime_label(d), to_string(d)}}
      />
      <.button variant="primary">Create token</.button>
    </.form>

    <h3 class="mt-8 mb-2 text-sm font-semibold">Active tokens</h3>
    <ul class="divide-y divide-line rounded-xl ring-1 ring-line">
      <li :for={t <- @tokens} id={"token-#{t.id}"} class="flex items-center gap-3 px-4 py-3">
        <.icon name="hero-key" class="size-5 text-muted" />
        <div class="min-w-0 flex-1 text-sm">
          <p class="font-semibold">{t.name}</p>
          <p class="text-muted">
            <code class="font-mono">{t.token_prefix}…</code>
            · {if t.last_used_at, do: "used #{ago(t.last_used_at)}", else: "never used"} · expires {Calendar.strftime(
              t.expires_at,
              "%b %-d, %Y"
            )}
          </p>
          <p class="mt-1 flex flex-wrap gap-1">
            <code
              :for={sc <- ApiToken.scope_list(t)}
              class="rounded bg-sunken px-1.5 py-0.5 font-mono text-[11px]"
            >{sc}</code>
          </p>
          <ol
            :if={@activity_for == t.id}
            id={"token-activity-#{t.id}"}
            class="mt-3 max-h-72 space-y-1 overflow-y-auto rounded-lg bg-sunken p-3 font-mono text-xs"
          >
            <li :for={e <- @activity} class="flex gap-3">
              <span class="shrink-0 text-muted">{Calendar.strftime(e.inserted_at, "%b %-d %H:%M:%S")}</span>
              <span class="min-w-0 flex-1 truncate">{e.action}{if e.target_id, do: " ##{e.target_id}"}</span>
              <span class={[e.outcome == "ok" && "text-ok", e.outcome != "ok" && "text-danger"]}>{e.outcome}</span>
            </li>
            <li :if={@activity == []} class="text-muted">Nothing yet.</li>
          </ol>
        </div>
        <.button
          size="sm"
          id={"token-activity-btn-#{t.id}"}
          phx-click="token_activity"
          phx-value-id={t.id}
        >{if @activity_for == t.id, do: "Hide", else: "Activity"}</.button>
        <.button
          size="sm"
          variant="danger"
          phx-click="revoke_token"
          phx-value-id={t.id}
          data-confirm={"Revoke \"#{t.name}\"? Anything using it will stop working."}
        >Revoke</.button>
      </li>
      <li :if={@tokens == []} class="px-4 py-8 text-center text-sm text-muted">No tokens yet.</li>
    </ul>
    """
  end

  defp lifetime_label(7), do: "7 days"
  defp lifetime_label(30), do: "30 days"
  defp lifetime_label(90), do: "90 days"
  defp lifetime_label(365), do: "1 year"
  defp lifetime_label(d), do: "#{d} days"

  defp upload_error(:too_large), do: "That photo is too large."
  defp upload_error(:not_accepted), do: "Use a JPG, PNG, WebP or HEIC photo."
  defp upload_error(other), do: to_string(other)
end
