defmodule ApertureWeb.UserLive.Settings do
  @moduledoc """
  Login and security: email, password, two-step sign-in (authenticator app,
  passkeys, recovery codes), signed-in devices, recent security activity and
  account deletion. Requires recent re-authentication.
  """
  use ApertureWeb, :live_view

  on_mount {ApertureWeb.UserAuth, :require_sudo_mode}

  alias Aperture.{Accounts, Audit, TwoFactor}
  alias Aperture.Accounts.User

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:settings}>
      <div class="grid gap-8 px-4 py-6 md:grid-cols-[220px_1fr] md:px-0">
        <ApertureWeb.SettingsLive.menu current={:security} admin={User.admin?(@current_scope.user)} />
        <div class="max-w-lg space-y-10">
          <section>
            <.header>
              Email<:subtitle>Used to log in. Changes apply right away.</:subtitle>
            </.header>
            <.form
              for={@email_form}
              id="email_form"
              phx-submit="update_email"
              phx-change="validate_email"
            >
              <.input
                field={@email_form[:email]}
                type="email"
                label="Email"
                autocomplete="username"
                spellcheck="false"
                required
              />
              <.button variant="primary" phx-disable-with="Saving…">Change email</.button>
            </.form>
          </section>

          <section>
            <.header>
              Password<:subtitle>Changing it logs you out everywhere else.</:subtitle>
            </.header>
            <.form
              for={@password_form}
              id="password_form"
              action={~p"/users/update-password"}
              method="post"
              phx-change="validate_password"
              phx-submit="update_password"
              phx-trigger-action={@trigger_submit}
            >
              <input
                name={@password_form[:login].name}
                type="hidden"
                id="hidden_user_login"
                value={@current_scope.user.username}
              />
              <.input
                field={@password_form[:password]}
                type="password"
                label="New password"
                autocomplete="new-password"
                required
              />
              <.input
                field={@password_form[:password_confirmation]}
                type="password"
                label="Confirm new password"
                autocomplete="new-password"
              />
              <.button variant="primary" phx-disable-with="Saving…">Change password</.button>
            </.form>
          </section>

          <section id="two-factor">
            <.header>
              Two-step sign-in<:subtitle>
                After your password, sign-in also asks for a code from an app or a passkey, so a stolen
                password alone can't get in.
              </:subtitle>
            </.header>

            <div
              :if={@recovery_codes}
              id="recovery-codes"
              class="mb-6 rounded-xl bg-ok/10 p-4 ring-1 ring-ok/40"
            >
              <p class="font-semibold">Save these recovery codes somewhere safe.</p>
              <p class="mt-1 text-sm text-muted">
                Each one signs you in once if you lose your phone or passkey. You won't see them again.
              </p>
              <ul class="mt-3 grid grid-cols-2 gap-1 font-mono text-sm">
                <li :for={c <- @recovery_codes}>{c}</li>
              </ul>
              <div class="mt-3 flex gap-2">
                <.button
                  size="sm"
                  id="copy-recovery"
                  phx-hook="Copy"
                  data-copy={Enum.join(@recovery_codes, "\n")}
                >Copy</.button>
                <.button size="sm" phx-click="dismiss_codes">I've saved them</.button>
              </div>
            </div>

            <div class="space-y-4">
              <div class="rounded-xl bg-surface p-4 ring-1 ring-line">
                <div class="flex items-center gap-3">
                  <.icon name="hero-device-phone-mobile" class="size-5 text-muted" />
                  <div class="flex-1">
                    <p class="font-semibold">Authenticator app</p>
                    <p class="text-sm text-muted">
                      {if @user.totp_enabled_at,
                        do: "On",
                        else: "Codes from an app such as 1Password or Google Authenticator."}
                    </p>
                  </div>
                  <.button
                    :if={!@user.totp_enabled_at && !@totp_setup}
                    size="sm"
                    phx-click="totp_start"
                    id="totp-start"
                  >
                    Set up
                  </.button>
                  <.button
                    :if={@user.totp_enabled_at}
                    size="sm"
                    variant="danger"
                    phx-click="totp_disable"
                    id="totp-disable"
                    data-confirm="Turn off the authenticator app?"
                  >Turn off</.button>
                </div>

                <div :if={@totp_setup} id="totp-setup" class="mt-4 border-t border-line pt-4">
                  <p class="text-sm">
                    Scan this with your authenticator app, then enter the code it shows.
                  </p>
                  <div class="mt-3 inline-block rounded-lg bg-white p-2">
                    {Phoenix.HTML.raw(@totp_setup.qr)}
                  </div>
                  <details class="mt-2 text-sm text-muted">
                    <summary class="cursor-pointer">Can't scan? Enter this key</summary>
                    <code class="mt-1 block font-mono break-all">{@totp_setup.key}</code>
                  </details>
                  <.form
                    for={@totp_form}
                    id="totp-confirm-form"
                    phx-submit="totp_confirm"
                    class="mt-3"
                  >
                    <.input
                      field={@totp_form[:code]}
                      label="Code"
                      inputmode="numeric"
                      autocomplete="one-time-code"
                      maxlength="8"
                      required
                    />
                    <div class="flex gap-2">
                      <.button variant="primary">Turn on</.button>
                      <.button type="button" phx-click="totp_cancel">Cancel</.button>
                    </div>
                  </.form>
                </div>
              </div>

              <div class="rounded-xl bg-surface p-4 ring-1 ring-line">
                <div class="flex items-center gap-3">
                  <.icon name="hero-finger-print" class="size-5 text-muted" />
                  <div class="flex-1">
                    <p class="font-semibold">Passkeys</p>
                    <p class="text-sm text-muted">
                      Face ID, Touch ID, Windows Hello or a security key.
                    </p>
                  </div>
                </div>
                <ul :if={@passkeys != []} class="mt-3 divide-y divide-line">
                  <li
                    :for={pk <- @passkeys}
                    id={"passkey-#{pk.id}"}
                    class="flex items-center gap-3 py-2 text-sm"
                  >
                    <span class="flex-1">
                      <span class="font-semibold">{pk.name}</span>
                      <span class="block text-muted">
                        Added {Calendar.strftime(pk.inserted_at, "%b %-d, %Y")}{if pk.last_used_at,
                          do: " · last used #{Calendar.strftime(pk.last_used_at, "%b %-d, %Y")}"}
                      </span>
                    </span>
                    <.button
                      size="sm"
                      variant="danger"
                      phx-click="passkey_delete"
                      phx-value-id={pk.id}
                      data-confirm={"Remove #{pk.name}?"}
                    >Remove</.button>
                  </li>
                </ul>
                <div class="mt-3 flex items-end gap-2">
                  <div class="flex-1">
                    <.input
                      name="passkey_name"
                      id="passkey-name"
                      value=""
                      label="Name"
                      placeholder="e.g. My iPhone"
                      maxlength="60"
                    />
                  </div>
                  <.button
                    id="passkey-add"
                    type="button"
                    class="mb-3"
                    phx-hook="PasskeyRegister"
                    data-name-input="#passkey-name"
                  >Add a passkey</.button>
                </div>
              </div>

              <div
                :if={User.two_factor?(@user)}
                class="flex items-center gap-3 rounded-xl bg-surface p-4 ring-1 ring-line"
              >
                <.icon name="hero-key" class="size-5 text-muted" />
                <div class="flex-1">
                  <p class="font-semibold">Recovery codes</p>
                  <p class="text-sm text-muted">{@recovery_left} unused</p>
                </div>
                <.button
                  size="sm"
                  phx-click="recovery_regenerate"
                  id="recovery-regenerate"
                  data-confirm="Make new recovery codes? The old ones stop working."
                >Make new codes</.button>
              </div>
            </div>
          </section>

          <section id="sessions">
            <.header>
              Where you're signed in<:subtitle>
                Browsers signed in to your account in the last 14 days.
              </:subtitle>
            </.header>
            <ul class="divide-y divide-line rounded-xl ring-1 ring-line">
              <li
                :for={sess <- @sessions}
                id={"session-#{sess.id}"}
                class="flex items-center gap-3 px-4 py-3 text-sm"
              >
                <.icon name="hero-computer-desktop" class="size-5 text-muted" />
                <div class="min-w-0 flex-1">
                  <p class="truncate font-semibold">{device_label(sess.user_agent)}</p>
                  <p class="text-muted">
                    {sess.ip || "unknown address"} · {if Accounts.current_session?(
                                                           sess,
                                                           @session_token
                                                         ),
                                                         do: "this browser",
                                                         else:
                                                           "last seen #{Calendar.strftime(sess.last_seen_at || sess.inserted_at, "%b %-d, %H:%M")}"}
                  </p>
                </div>
                <.button
                  :if={!Accounts.current_session?(sess, @session_token)}
                  size="sm"
                  phx-click="session_sign_out"
                  phx-value-id={sess.id}
                >Sign out</.button>
              </li>
            </ul>
          </section>

          <section :if={@devices != []} id="devices">
            <.header>
              Apps<:subtitle>
                Phones signed in to the Aperture app.
              </:subtitle>
            </.header>
            <ul class="divide-y divide-line rounded-xl ring-1 ring-line">
              <li
                :for={d <- @devices}
                id={"device-#{d.id}"}
                class="flex items-center gap-3 px-4 py-3 text-sm"
              >
                <.icon name="hero-device-phone-mobile" class="size-5 text-muted" />
                <div class="min-w-0 flex-1">
                  <p class="truncate font-semibold">{d.name}</p>
                  <p class="text-muted">
                    {d.ip || "unknown address"} · last used {Calendar.strftime(
                      d.last_used_at || d.inserted_at,
                      "%b %-d, %H:%M"
                    )}
                  </p>
                </div>
                <.button size="sm" phx-click="device_sign_out" phx-value-id={d.id}>Sign out</.button>
              </li>
            </ul>
          </section>

          <section id="security-activity">
            <.header>
              Recent security activity<:subtitle>
                Sign-ins, failed attempts and changes to how you sign in.
              </:subtitle>
            </.header>
            <ol class="max-h-80 divide-y divide-line overflow-y-auto rounded-xl text-sm ring-1 ring-line">
              <li :for={e <- @activity} class="flex gap-3 px-4 py-2">
                <span class="min-w-0 flex-1">
                  <span class={[
                    "font-semibold",
                    e.action in ~w(sign_in_failed sign_in_blocked second_factor_failed second_factor_blocked) &&
                      "text-danger"
                  ]}>
                    {activity_label(e.action)}
                  </span>
                  <span :if={e.ip} class="text-muted"> · {e.ip}</span>
                </span>
                <span class="shrink-0 text-muted">{Calendar.strftime(e.inserted_at, "%b %-d, %H:%M")}</span>
              </li>
              <li :if={@activity == []} class="px-4 py-6 text-center text-muted">Nothing yet.</li>
            </ol>
          </section>

          <section class="border-t border-line pt-8">
            <.header>
              Delete account<:subtitle>
                Removes your profile, posts, stories, messages and media for good.
              </:subtitle>
            </.header>
            <form
              id="delete_account_form"
              phx-submit="delete_account"
              class="flex flex-wrap items-end gap-3"
            >
              <div class="min-w-48 flex-1">
                <.input
                  name="confirm"
                  value=""
                  label={"Type #{@current_scope.user.username} to confirm"}
                  autocomplete="off"
                />
              </div>
              <.button variant="danger" class="mb-3">Delete account</.button>
            </form>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     socket
     |> assign(:page_title, "Login & security")
     |> assign(
       session_token: session["user_token"],
       totp_setup: nil,
       totp_form: to_form(%{"code" => ""}, as: :totp),
       recovery_codes: nil,
       passkey_challenge: nil
     )
     |> load_security(user)
     |> assign(
       :email_form,
       to_form(Accounts.change_user_email(user, %{}, validate_unique: false))
     )
     |> assign(
       :password_form,
       to_form(Accounts.change_user_password(user, %{}, hash_password: false))
     )
     |> assign(:trigger_submit, false)}
  end

  @impl true
  def handle_event("validate_email", %{"user" => params}, socket) do
    form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: form)}
  end

  def handle_event("update_email", %{"user" => params}, socket) do
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.update_user_email_now(user, params) do
      {:ok, _user} ->
        {:noreply,
         socket |> put_flash(:info, "Email updated.") |> push_navigate(to: ~p"/accounts/security")}

      {:error, cs} ->
        {:noreply, assign(socket, :email_form, to_form(cs, action: :insert))}
    end
  end

  def handle_event("validate_password", %{"user" => params}, socket) do
    form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: form)}
  end

  def handle_event("update_password", %{"user" => params}, socket) do
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_password(user, params) do
      %{valid?: true} = cs ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(cs))}

      cs ->
        {:noreply, assign(socket, password_form: to_form(cs, action: :insert))}
    end
  end

  ## Two-step sign-in

  def handle_event("totp_start", _, socket) do
    secret = TwoFactor.new_totp_secret()
    uri = TwoFactor.totp_uri(socket.assigns.user, secret)

    {:noreply,
     assign(socket,
       totp_setup: %{
         secret: secret,
         qr: TwoFactor.qr_svg(uri),
         key: secret |> Base.encode32(padding: false) |> String.replace(~r/(.{4})/, "\\1 ")
       },
       totp_form: to_form(%{"code" => ""}, as: :totp)
     )}
  end

  def handle_event("totp_cancel", _, socket), do: {:noreply, assign(socket, :totp_setup, nil)}

  def handle_event("totp_confirm", %{"totp" => %{"code" => code}}, socket) do
    case TwoFactor.enable_totp(socket.assigns.user, socket.assigns.totp_setup.secret, code) do
      {:ok, user, codes} ->
        {:noreply,
         socket
         |> assign(totp_setup: nil, recovery_codes: codes)
         |> load_security(user)
         |> put_flash(:info, "Two-step sign-in is on.")}

      {:error, :invalid_code} ->
        {:noreply,
         assign(socket,
           totp_form:
             to_form(%{"code" => ""},
               as: :totp,
               errors: [code: {"That code didn't match. Try the next one.", []}]
             )
         )}
    end
  end

  def handle_event("totp_disable", _, socket) do
    if must_keep_two_factor?(socket, :totp) do
      {:noreply,
       put_flash(socket, :error, "This server requires two-step sign-in. Add a passkey first.")}
    else
      {:ok, user} = TwoFactor.disable_totp(socket.assigns.user)

      {:noreply,
       socket |> load_security(user) |> put_flash(:info, "Authenticator app turned off.")}
    end
  end

  def handle_event("passkey_register_begin", _, socket) do
    {challenge, options} = TwoFactor.registration_challenge(socket.assigns.user)
    {:reply, %{options: options}, assign(socket, :passkey_challenge, challenge)}
  end

  def handle_event("passkey_register_finish", %{"name" => name} = response, socket) do
    with %{} = challenge <- socket.assigns.passkey_challenge,
         {:ok, _passkey, codes} <-
           TwoFactor.register_passkey(socket.assigns.user, challenge, response, name) do
      user = Accounts.get_user!(socket.assigns.user.id)

      {:noreply,
       socket
       |> assign(passkey_challenge: nil, recovery_codes: codes || socket.assigns.recovery_codes)
       |> load_security(user)
       |> put_flash(:info, "Passkey added.")}
    else
      _ ->
        {:noreply,
         socket
         |> assign(:passkey_challenge, nil)
         |> put_flash(:error, "That passkey couldn't be added.")}
    end
  end

  def handle_event("passkey_cancel", _, socket) do
    {:noreply, assign(socket, :passkey_challenge, nil)}
  end

  def handle_event("passkey_delete", %{"id" => id}, socket) do
    if must_keep_two_factor?(socket, {:passkey, id}) do
      {:noreply,
       put_flash(
         socket,
         :error,
         "This server requires two-step sign-in. Set up another method first."
       )}
    else
      TwoFactor.delete_passkey(socket.assigns.user, id)
      user = Accounts.get_user!(socket.assigns.user.id)
      {:noreply, socket |> load_security(user) |> put_flash(:info, "Passkey removed.")}
    end
  end

  def handle_event("recovery_regenerate", _, socket) do
    codes = TwoFactor.regenerate_recovery_codes(socket.assigns.user)
    {:noreply, socket |> assign(:recovery_codes, codes) |> load_security(socket.assigns.user)}
  end

  def handle_event("dismiss_codes", _, socket),
    do: {:noreply, assign(socket, :recovery_codes, nil)}

  ## Sessions

  def handle_event("session_sign_out", %{"id" => id}, socket) do
    user = socket.assigns.user

    with {:ok, row} <- Accounts.delete_user_session(user, id) do
      ApertureWeb.UserAuth.disconnect_sessions([row])
      Audit.security(user, "session_signed_out", target_type: "session", target_id: row.id)
    end

    {:noreply, socket |> load_security(user) |> put_flash(:info, "Signed out.")}
  end

  def handle_event("device_sign_out", %{"id" => id}, socket) do
    user = socket.assigns.user
    Aperture.Devices.revoke_device(user, id)
    {:noreply, socket |> load_security(user) |> put_flash(:info, "Signed out.")}
  end

  def handle_event("delete_account", %{"confirm" => confirm}, socket) do
    user = socket.assigns.current_scope.user

    if String.downcase(String.trim(confirm)) == String.downcase(user.username) do
      {:ok, _} = Accounts.delete_user(user)
      {:noreply, socket |> put_flash(:info, "Your account was deleted.") |> redirect(to: ~p"/")}
    else
      {:noreply, put_flash(socket, :error, "Type your username exactly to confirm.")}
    end
  end

  defp load_security(socket, %User{} = user) do
    assign(socket,
      user: user,
      passkeys: TwoFactor.list_passkeys(user),
      recovery_left: TwoFactor.remaining_recovery_codes(user),
      sessions: Accounts.list_user_sessions(user),
      devices: Aperture.Devices.list_devices(user),
      activity: Audit.list_security(user, 30)
    )
  end

  # Under a server-wide two-factor rule, removing the last method isn't allowed.
  defp must_keep_two_factor?(socket, removing) do
    user = socket.assigns.user
    passkeys = socket.assigns.passkeys

    remaining =
      case removing do
        :totp -> length(passkeys)
        {:passkey, _id} -> if(user.totp_enabled_at, do: 1, else: 0) + length(passkeys) - 1
      end

    Aperture.Server.require_two_factor?() and remaining < 1
  end

  @doc false
  def device_label(nil), do: "Unknown browser"

  def device_label(ua) do
    browser =
      cond do
        ua =~ "Edg/" -> "Edge"
        ua =~ "Firefox/" -> "Firefox"
        ua =~ "Chrome/" -> "Chrome"
        ua =~ "Safari/" -> "Safari"
        true -> "Browser"
      end

    os =
      cond do
        ua =~ "iPhone" -> "iPhone"
        ua =~ "iPad" -> "iPad"
        ua =~ "Android" -> "Android"
        ua =~ "Mac OS X" -> "Mac"
        ua =~ "Windows" -> "Windows"
        ua =~ "Linux" -> "Linux"
        true -> nil
      end

    if os, do: "#{browser} on #{os}", else: browser
  end

  @activity_labels %{
    "signed_in" => "Signed in",
    "signed_out" => "Signed out",
    "sign_in_failed" => "Wrong password entered",
    "sign_in_blocked" => "Sign-in paused after too many attempts",
    "second_factor_failed" => "Wrong two-step code",
    "second_factor_blocked" => "Two-step sign-in paused after too many attempts",
    "password_confirmed" => "Password confirmed",
    "password_changed" => "Password changed",
    "password_reset" => "Password reset from a link",
    "password_reset_created_by_admin" => "An admin created a password reset link",
    "totp_enabled" => "Authenticator app turned on",
    "totp_disabled" => "Authenticator app turned off",
    "passkey_added" => "Passkey added",
    "passkey_removed" => "Passkey removed",
    "recovery_code_used" => "Recovery code used",
    "recovery_codes_regenerated" => "New recovery codes made",
    "two_factor_reset_by_admin" => "An admin turned off two-step sign-in",
    "session_signed_out" => "A browser was signed out",
    "device_signed_in" => "The app was signed in on a phone",
    "device_signed_out" => "A phone was signed out of the app",
    "device_token_reused" => "A phone was signed out: its sign-in was used twice",
    "token_created" => "API token created",
    "token_revoked" => "API token revoked",
    "account_created" => "Account created",
    "role_changed_by_admin" => "An admin changed your role"
  }

  @doc false
  def activity_label(action),
    do: Map.get(@activity_labels, action, String.replace(action, "_", " "))
end
