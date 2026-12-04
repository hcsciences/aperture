defmodule ApertureWeb.UserLive.Login do
  use ApertureWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-2xl font-extrabold tracking-tight">
        {if @current_scope, do: "Confirm it's you", else: "Log in"}
      </h1>
      <p :if={@current_scope} class="mt-1 text-sm text-muted">
        Enter your password again to change sensitive settings.
      </p>

      <.form
        for={@form}
        id="login_form"
        action={~p"/users/log-in"}
        phx-submit="submit"
        phx-trigger-action={@trigger_submit}
        class="mt-6"
      >
        <.input
          readonly={!!@current_scope}
          field={@form[:login]}
          label="Username or email"
          autocomplete="username"
          spellcheck="false"
          autocapitalize="none"
          required
          phx-mounted={!@current_scope && JS.focus()}
        />
        <.input
          field={@form[:password]}
          type="password"
          label="Password"
          autocomplete="current-password"
          required
          phx-mounted={@current_scope && JS.focus()}
        />
        <input type="hidden" name={@form[:remember_me].name} value="true" />
        <.button variant="primary" class="mt-2 w-full" phx-disable-with="Logging in…">Log in</.button>
      </.form>
      <:footer>
        <p :if={!@current_scope} class="text-muted">
          New here?
          <.link navigate={~p"/accounts/signup"} class="font-semibold text-action">Create an account</.link>
        </p>
      </:footer>
    </Layouts.auth>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    login =
      Phoenix.Flash.get(socket.assigns.flash, :login) ||
        get_in(socket.assigns, [:current_scope, Access.key(:user), Access.key(:username)])

    {:ok,
     socket
     |> assign(:page_title, "Log in")
     |> assign(form: to_form(%{"login" => login}, as: "user"), trigger_submit: false)}
  end

  @impl true
  def handle_event("submit", _params, socket),
    do: {:noreply, assign(socket, :trigger_submit, true)}
end
