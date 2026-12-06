defmodule ApertureWeb.AdminLive do
  @moduledoc """
  Server administration, for admins only: reports waiting for review (dismiss,
  remove the content, or suspend the account), members (roles, password reset
  links, turning off two-step sign-in for someone locked out, suspensions),
  invite links, and server settings (sign-up mode, public viewing, required
  two-step sign-in).
  """
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Moderation, Server}
  alias Aperture.Accounts.User
  alias Aperture.Moderation.Report

  @impl true
  def mount(_params, _session, socket) do
    if User.admin?(socket.assigns.current_scope.user) do
      {:ok, assign(socket, new_invite: nil, reset_link: nil)}
    else
      {:ok, socket |> put_flash(:error, "That page is for server admins.") |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    with_admin(socket, fn socket -> {:noreply, load(socket, socket.assigns.live_action)} end)
  end

  # The role is checked again on every event, so an admin who is demoted
  # can't keep using a page they opened earlier.
  defp with_admin(socket, fun) do
    case Accounts.current_admin(socket.assigns.current_scope.user) do
      %User{} = admin ->
        fun.(assign(socket, :admin, admin))

      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "That page is for server admins.")
         |> push_navigate(to: ~p"/")}
    end
  end

  defp admin(socket), do: socket.assigns.admin

  defp load(socket, :members) do
    users = Accounts.list_users_for_admin()

    assign(socket,
      page_title: "Members",
      users: users,
      passkey_users: users |> Enum.filter(&Accounts.has_passkeys?/1) |> MapSet.new(& &1.id)
    )
  end

  defp load(socket, :reports) do
    assign(socket,
      page_title: "Reports",
      reports: Moderation.list_open(admin(socket))
    )
  end

  defp load(socket, :invites) do
    assign(socket,
      page_title: "Invites",
      invites: Accounts.list_open_invites(),
      invite_form: to_form(%{"note" => "", "expires_in_days" => "7"}, as: :invite)
    )
  end

  defp load(socket, :settings) do
    assign(socket,
      page_title: "Server settings",
      settings_form: to_form(Server.change_settings())
    )
  end

  ## Events

  @impl true
  def handle_event(event, params, socket),
    do: with_admin(socket, &event(event, params, &1))

  defp event("set_role", %{"id" => id, "role" => role}, socket) do
    user = Accounts.get_user!(id)

    case Accounts.set_role(admin(socket), user, role) do
      {:ok, _} ->
        # Open pages pick up the new role when they reconnect.
        ApertureWeb.UserAuth.disconnect_sessions(Accounts.list_user_sessions(user))

        {:noreply, socket |> put_flash(:info, "Role updated.") |> load(:members)}

      {:error, :last_admin} ->
        {:noreply, put_flash(socket, :error, "The server needs at least one admin.")}

      _ ->
        {:noreply, put_flash(socket, :error, "That didn't work.")}
    end
  end

  defp event("resolve", %{"type" => type, "id" => id, "action" => action}, socket) do
    message =
      case action do
        "dismiss" -> "Report dismissed."
        "remove" -> "Removed."
        "suspend" -> "Account suspended."
      end

    case Moderation.resolve(admin(socket), type, String.to_integer(id), action) do
      :ok -> {:noreply, socket |> put_flash(:info, message) |> load(:reports)}
      {:error, :not_found} -> {:noreply, load(socket, :reports)}
      _ -> {:noreply, put_flash(socket, :error, "That didn't work.")}
    end
  end

  defp event("suspend", %{"id" => id}, socket) do
    case Accounts.suspend_user(admin(socket), Accounts.get_user!(id)) do
      {:ok, u} ->
        {:noreply, socket |> put_flash(:info, "@#{u.username} is suspended.") |> load(:members)}

      _ ->
        {:noreply, put_flash(socket, :error, "Admins can't be suspended. Remove admin first.")}
    end
  end

  defp event("unsuspend", %{"id" => id}, socket) do
    {:ok, u} = Accounts.unsuspend_user(admin(socket), Accounts.get_user!(id))
    {:noreply, socket |> put_flash(:info, "@#{u.username} can sign in again.") |> load(:members)}
  end

  defp event("reset_password", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)
    {:ok, token} = Accounts.create_password_reset(admin(socket), user)

    {:noreply,
     assign(socket, :reset_link, %{
       username: user.username,
       url: url(~p"/accounts/reset/#{token}")
     })}
  end

  defp event("dismiss_reset", _, socket), do: {:noreply, assign(socket, :reset_link, nil)}

  defp event("reset_two_factor", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)
    {:ok, _} = Accounts.admin_reset_two_factor(admin(socket), user)

    {:noreply,
     socket
     |> put_flash(:info, "Two-step sign-in turned off for @#{user.username}.")
     |> load(:members)}
  end

  defp event("create_invite", %{"invite" => params}, socket) do
    {:ok, invite} = Accounts.create_invite(admin(socket), params)

    {:noreply,
     socket
     |> assign(:new_invite, url(~p"/accounts/signup?invite=#{invite.plaintext}"))
     |> load(:invites)}
  end

  defp event("revoke_invite", %{"id" => id}, socket) do
    Accounts.revoke_invite(admin(socket), id)
    {:noreply, socket |> put_flash(:info, "Invite revoked.") |> load(:invites)}
  end

  defp event("dismiss_invite", _, socket), do: {:noreply, assign(socket, :new_invite, nil)}

  defp event("save_settings", %{"settings" => params}, socket) do
    case Server.update_settings(params) do
      {:ok, settings} ->
        Aperture.Audit.security(admin(socket), "server_settings_changed",
          metadata: Map.take(settings, [:signup_mode, :public_viewing, :require_two_factor])
        )

        {:noreply, socket |> put_flash(:info, "Settings saved.") |> load(:settings)}

      {:error, cs} ->
        {:noreply, assign(socket, :settings_form, to_form(cs))}
    end
  end

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:settings}>
      <div class="grid gap-6 px-4 pt-4 sm:px-0 md:grid-cols-[220px_1fr]">
        <div>
          <h1 class="mb-3 text-xl font-bold tracking-tight">Settings</h1>
          <ApertureWeb.SettingsLive.menu current={:admin} admin />
        </div>
        <div class="min-w-0 max-w-2xl">
          <nav class="mb-6 flex gap-2 text-sm font-semibold" aria-label="Server admin">
            <.link
              :for={
                {action, label, path} <- [
                  {:reports, "Reports", ~p"/admin/reports"},
                  {:members, "Members", ~p"/admin"},
                  {:invites, "Invites", ~p"/admin/invites"},
                  {:settings, "Settings", ~p"/admin/settings"}
                ]
              }
              patch={path}
              aria-current={@live_action == action && "page"}
              class={[
                "rounded-full px-3 py-1.5",
                @live_action == action && "bg-ink text-paper",
                @live_action != action && "bg-sunken text-muted hover:text-ink"
              ]}
            >{label}</.link>
          </nav>
          <%= case @live_action do %>
            <% :reports -> %>
              <.reports reports={@reports} />
            <% :members -> %>
              <.members
                users={@users}
                passkey_users={@passkey_users}
                me={@current_scope.user}
                reset_link={@reset_link}
              />
            <% :invites -> %>
              <.invites invites={@invites} form={@invite_form} new_invite={@new_invite} />
            <% :settings -> %>
              <.settings form={@settings_form} />
          <% end %>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp members(assigns) do
    ~H"""
    <div :if={@reset_link} id="reset-link" class="mb-4 rounded-xl bg-ok/10 p-4 ring-1 ring-ok/40">
      <p class="font-semibold">Password reset link for @{@reset_link.username}</p>
      <p class="mt-1 text-sm text-muted">
        Give it to them in person or over a channel you trust. It works once, within 24 hours, and signs
        them out everywhere.
      </p>
      <div class="mt-2 flex items-center gap-2">
        <code class="min-w-0 flex-1 truncate rounded-md bg-surface px-3 py-2 font-mono text-xs ring-1 ring-line">{@reset_link.url}</code>
        <.button size="sm" id="copy-reset" phx-hook="Copy" data-copy={@reset_link.url}>Copy</.button>
      </div>
      <button
        type="button"
        phx-click="dismiss_reset"
        class="mt-2 cursor-pointer text-sm font-semibold text-muted"
      >Done</button>
    </div>

    <ul class="divide-y divide-line rounded-xl ring-1 ring-line">
      <li :for={u <- @users} id={"member-#{u.id}"} class="flex flex-wrap items-center gap-3 px-4 py-3">
        <div class="min-w-0 flex-1 text-sm">
          <p class="font-semibold">
            @{u.username}
            <span
              :if={u.role == "admin"}
              class="ml-1 rounded-full bg-sunken px-2 py-0.5 text-[11px] font-semibold"
            >admin</span>
            <span
              :if={u.suspended_at}
              class="ml-1 rounded-full bg-heart/10 px-2 py-0.5 text-[11px] font-semibold text-heart"
            >suspended</span>
          </p>
          <p class="text-muted">
            {if u.totp_enabled_at || MapSet.member?(@passkey_users, u.id),
              do: "Two-step sign-in on",
              else: "Password only"} · joined {Calendar.strftime(u.inserted_at, "%b %-d, %Y")}
          </p>
        </div>
        <div :if={u.id != @me.id} class="flex flex-wrap gap-2">
          <.button
            size="sm"
            phx-click="set_role"
            phx-value-id={u.id}
            phx-value-role={if u.role == "admin", do: "member", else: "admin"}
            data-confirm={
              if u.role == "admin",
                do: "Remove admin from @#{u.username}?",
                else: "Make @#{u.username} an admin? Admins can manage every account."
            }
          >{if u.role == "admin", do: "Remove admin", else: "Make admin"}</.button>
          <.button size="sm" phx-click="reset_password" phx-value-id={u.id} id={"reset-#{u.id}"}>Reset password</.button>
          <.button
            :if={u.totp_enabled_at || MapSet.member?(@passkey_users, u.id)}
            size="sm"
            variant="danger"
            phx-click="reset_two_factor"
            phx-value-id={u.id}
            data-confirm={"Turn off two-step sign-in for @#{u.username}? Only do this if you've confirmed it's really them."}
          >Turn off two-step</.button>
          <.button
            :if={u.role != "admin" and is_nil(u.suspended_at)}
            size="sm"
            variant="danger"
            phx-click="suspend"
            phx-value-id={u.id}
            id={"suspend-#{u.id}"}
            data-confirm={"Suspend @#{u.username}? They're signed out everywhere, can't sign in, and their profile, posts and comments are hidden until you lift it."}
          >Suspend</.button>
          <.button
            :if={u.suspended_at}
            size="sm"
            phx-click="unsuspend"
            phx-value-id={u.id}
            id={"unsuspend-#{u.id}"}
          >Lift suspension</.button>
        </div>
      </li>
    </ul>
    """
  end

  defp reports(assigns) do
    ~H"""
    <p class="mb-4 text-sm text-muted">
      Things people on this server reported. Look at each one and decide within a day: the person
      reported never learns who reported them.
    </p>
    <ul id="reports" class="space-y-3">
      <li
        :for={item <- @reports}
        id={"report-#{item.key}"}
        class="rounded-xl bg-surface p-4 ring-1 ring-line"
      >
        <div class="flex flex-wrap items-baseline justify-between gap-2">
          <p class="font-semibold">
            {subject_label(item.subject_type)} by @{item.subject_user.username}
          </p>
          <p class="text-xs text-muted">
            {length(item.reports)} {if length(item.reports) == 1, do: "report", else: "reports"}
          </p>
        </div>
        <.subject_preview item={item} />
        <ul class="mt-3 space-y-1 text-sm">
          <li :for={r <- item.reports}>
            <span class="font-semibold">{Report.reason_label(r.reason)}</span>
            <span class="text-muted">
              from {if r.reporter, do: "@" <> r.reporter.username, else: "a deleted account"}, {Calendar.strftime(
                r.inserted_at,
                "%b %-d, %-I:%M %p"
              )}
            </span>
            <span :if={r.details} class="block text-muted">“{r.details}”</span>
          </li>
        </ul>
        <div class="mt-4 flex flex-wrap gap-2">
          <.button
            size="sm"
            phx-click="resolve"
            phx-value-type={item.subject_type}
            phx-value-id={item.subject_id}
            phx-value-action="dismiss"
            id={"dismiss-#{item.key}"}
          >Dismiss</.button>
          <.button
            :if={item.subject_type != "user" and item.content}
            size="sm"
            variant="danger"
            phx-click="resolve"
            phx-value-type={item.subject_type}
            phx-value-id={item.subject_id}
            phx-value-action="remove"
            id={"remove-#{item.key}"}
            data-confirm={"Delete this #{item.subject_type}? This can't be undone."}
          >Remove {item.subject_type}</.button>
          <.button
            :if={item.subject_user.role != "admin"}
            size="sm"
            variant="danger"
            phx-click="resolve"
            phx-value-type={item.subject_type}
            phx-value-id={item.subject_id}
            phx-value-action="suspend"
            id={"suspend-#{item.key}"}
            data-confirm={"Suspend @#{item.subject_user.username}? They're signed out everywhere and hidden until you lift it from Members."}
          >Suspend @{item.subject_user.username}</.button>
        </div>
      </li>
      <li :if={@reports == []} class="rounded-xl px-4 py-10 text-center text-muted ring-1 ring-line">
        Nothing to review.
      </li>
    </ul>
    """
  end

  defp subject_label("user"), do: "Account"
  defp subject_label(type), do: String.capitalize(type)

  defp subject_preview(%{item: %{content: nil}} = assigns) do
    ~H"""
    <p class="mt-2 text-sm text-muted">Already deleted.</p>
    <p :if={hd(@item.reports).excerpt} class="mt-1 text-sm">
      It said: “{hd(@item.reports).excerpt}”
    </p>
    """
  end

  defp subject_preview(%{item: %{subject_type: "post"}} = assigns) do
    ~H"""
    <div class="mt-3 flex gap-3">
      <img
        :for={m <- Enum.take(@item.content.media, 3)}
        src={Aperture.Media.thumb_url(m)}
        alt=""
        class="size-20 rounded-lg object-cover ring-1 ring-line"
      />
      <p class="min-w-0 flex-1 text-sm">{@item.content.caption}</p>
    </div>
    """
  end

  defp subject_preview(%{item: %{subject_type: "story"}} = assigns) do
    ~H"""
    <div class="mt-3 flex gap-3">
      <img
        :if={@item.content.media}
        src={Aperture.Media.thumb_url(@item.content.media)}
        alt=""
        class="h-28 w-16 rounded-lg object-cover ring-1 ring-line"
      />
      <p class="min-w-0 flex-1 text-sm">{@item.content.caption}</p>
    </div>
    """
  end

  defp subject_preview(%{item: %{subject_type: "user"}} = assigns) do
    ~H"""
    <p class="mt-2 text-sm">
      {@item.content.name}
      <span :if={@item.content.bio} class="text-muted">· {@item.content.bio}</span>
    </p>
    """
  end

  defp subject_preview(assigns) do
    ~H"""
    <p class="mt-2 text-sm">“{@item.content.body}”</p>
    """
  end

  defp invites(assigns) do
    ~H"""
    <div :if={@new_invite} id="new-invite" class="mb-4 rounded-xl bg-ok/10 p-4 ring-1 ring-ok/40">
      <p class="font-semibold">Copy this invite link now. You won't see it again.</p>
      <div class="mt-2 flex items-center gap-2">
        <code class="min-w-0 flex-1 truncate rounded-md bg-surface px-3 py-2 font-mono text-xs ring-1 ring-line">{@new_invite}</code>
        <.button size="sm" id="copy-invite" phx-hook="Copy" data-copy={@new_invite}>Copy</.button>
      </div>
      <button
        type="button"
        phx-click="dismiss_invite"
        class="mt-2 cursor-pointer text-sm font-semibold text-muted"
      >Done</button>
    </div>

    <.form
      for={@form}
      id="invite-form"
      phx-submit="create_invite"
      class="rounded-xl bg-surface p-4 ring-1 ring-line"
    >
      <.input
        field={@form[:note]}
        label="Who is it for? (only you see this)"
        placeholder="e.g. Grandma"
        maxlength="80"
      />
      <.input
        field={@form[:expires_in_days]}
        type="select"
        label="Expires after"
        options={[{"1 day", "1"}, {"7 days", "7"}, {"30 days", "30"}]}
      />
      <.button variant="primary">Create invite link</.button>
    </.form>

    <h3 class="mt-8 mb-2 text-sm font-semibold">Open invites</h3>
    <ul class="divide-y divide-line rounded-xl ring-1 ring-line">
      <li :for={i <- @invites} id={"invite-#{i.id}"} class="flex items-center gap-3 px-4 py-3 text-sm">
        <div class="flex-1">
          <p class="font-semibold">{i.note || "Invite"}</p>
          <p class="text-muted">
            By @{i.created_by.username} · expires {Calendar.strftime(i.expires_at, "%b %-d, %Y")}
          </p>
        </div>
        <.button size="sm" variant="danger" phx-click="revoke_invite" phx-value-id={i.id}>Revoke</.button>
      </li>
      <li :if={@invites == []} class="px-4 py-8 text-center text-muted">No open invites.</li>
    </ul>
    """
  end

  defp settings(assigns) do
    ~H"""
    <.form for={@form} id="server-settings-form" phx-submit="save_settings" class="space-y-2">
      <.input
        field={@form[:signup_mode]}
        type="select"
        label="Who can create an account"
        options={[
          {"People with an invite link (recommended)", "invite"},
          {"Anyone who can reach this server", "open"},
          {"Nobody: sign-up is closed", "closed"}
        ]}
      />
      <.input
        field={@form[:public_viewing]}
        type="checkbox"
        label="Let people who aren't signed in see public accounts"
      />
      <p class="-mt-1 mb-4 pl-7 text-sm text-muted">
        Off keeps everything on this server hidden from anyone without an account.
      </p>
      <.input
        field={@form[:require_two_factor]}
        type="checkbox"
        label="Require two-step sign-in for everyone"
      />
      <p class="-mt-1 mb-4 pl-7 text-sm text-muted">
        People without it are asked to turn it on the next time they open Tinroll.
      </p>
      <.button variant="primary">Save settings</.button>
    </.form>
    """
  end
end
