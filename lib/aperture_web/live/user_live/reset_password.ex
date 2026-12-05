defmodule ApertureWeb.UserLive.ResetPassword do
  @moduledoc "Sets a new password from a single-use link an admin created."
  use ApertureWeb, :live_view

  alias Aperture.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-2xl font-extrabold tracking-tight">Choose a new password</h1>
      <p class="mt-1 text-sm text-muted">
        For @{@user.username}. This signs you out everywhere else.
      </p>
      <.form
        for={@form}
        id="reset-password-form"
        phx-submit="reset"
        phx-change="validate"
        class="mt-6"
      >
        <.input
          field={@form[:password]}
          type="password"
          label="New password"
          autocomplete="new-password"
          hint="At least 12 characters."
          required
        />
        <.input
          field={@form[:password_confirmation]}
          type="password"
          label="Confirm new password"
          autocomplete="new-password"
          required
        />
        <.button variant="primary" class="mt-2 w-full" phx-disable-with="Saving…">Set password</.button>
      </.form>
    </Layouts.auth>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    case Accounts.get_user_by_reset_password_token(token) do
      nil ->
        {:ok,
         socket
         |> put_flash(
           :error,
           "That reset link is invalid or has expired. Ask an admin for a new one."
         )
         |> redirect(to: ~p"/accounts/login")}

      user ->
        {:ok,
         assign(socket,
           page_title: "Reset password",
           user: user,
           form: to_form(Accounts.change_user_password(user, %{}, hash_password: false))
         )}
    end
  end

  @impl true
  def handle_event("validate", %{"user" => params}, socket) do
    form =
      socket.assigns.user
      |> Accounts.change_user_password(params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, form: form)}
  end

  def handle_event("reset", %{"user" => params}, socket) do
    case Accounts.reset_user_password(socket.assigns.user, params) do
      {:ok, {_user, expired}} ->
        ApertureWeb.UserAuth.disconnect_sessions(expired)

        {:noreply,
         socket
         |> put_flash(:info, "Password set. Log in with your new password.")
         |> redirect(to: ~p"/accounts/login")}

      {:error, cs} ->
        {:noreply, assign(socket, form: to_form(cs, action: :insert))}
    end
  end
end
