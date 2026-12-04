defmodule ApertureWeb.UserLive.Settings do
  @moduledoc "Email, password and account deletion. Requires recent re-authentication."
  use ApertureWeb, :live_view

  on_mount {ApertureWeb.UserAuth, :require_sudo_mode}

  alias Aperture.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active={:settings}>
      <div class="grid gap-8 px-4 py-6 md:grid-cols-[220px_1fr] md:px-0">
        <ApertureWeb.SettingsLive.menu current={:security} />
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
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     socket
     |> assign(:page_title, "Login & security")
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

  def handle_event("delete_account", %{"confirm" => confirm}, socket) do
    user = socket.assigns.current_scope.user

    if String.downcase(String.trim(confirm)) == String.downcase(user.username) do
      {:ok, _} = Accounts.delete_user(user)
      {:noreply, socket |> put_flash(:info, "Your account was deleted.") |> redirect(to: ~p"/")}
    else
      {:noreply, put_flash(socket, :error, "Type your username exactly to confirm.")}
    end
  end
end
