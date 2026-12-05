defmodule ApertureWeb.AdminLive do
  @moduledoc """
  Server administration, for admins only: members (roles, password reset
  links, turning off two-step sign-in for someone locked out), invite links,
  and server settings (sign-up mode, public viewing, required two-step sign-in).
  """
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, Server}
  alias Aperture.Accounts.User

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
        </div>
      </li>
    </ul>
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
        People without it are asked to turn it on the next time they open Aperture.
      </p>
      <.button variant="primary">Save settings</.button>
    </.form>
    """
  end
end
