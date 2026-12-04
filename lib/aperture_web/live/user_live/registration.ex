defmodule ApertureWeb.UserLive.Registration do
  use ApertureWeb, :live_view

  alias Aperture.Accounts
  alias Aperture.Accounts.User

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-2xl font-extrabold tracking-tight">Create your account</h1>
      <p class="mt-1 text-sm text-muted">Pick a username. You can change everything else later.</p>

      <.form
        for={@form}
        id="registration_form"
        phx-submit="save"
        phx-change="validate"
        phx-trigger-action={@trigger_submit}
        action={~p"/users/log-in?_action=registered"}
        method="post"
        class="mt-6"
      >
        <.input
          field={@form[:username]}
          label="Username"
          autocomplete="username"
          autocapitalize="none"
          spellcheck="false"
          required
          phx-mounted={JS.focus()}
          phx-debounce="300"
        />
        <.input field={@form[:name]} label="Name" autocomplete="name" />
        <.input
          field={@form[:email]}
          type="email"
          label="Email"
          autocomplete="email"
          spellcheck="false"
          required
          phx-debounce="blur"
        />
        <.input
          field={@form[:password]}
          type="password"
          label="Password"
          autocomplete="new-password"
          hint="At least 12 characters."
          required
          phx-debounce="blur"
        />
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
          hint="AI agent accounts show an AI label next to their name."
        />
        <%!-- After a successful insert, the browser submits these to the session controller to log in. --%>
        <input type="hidden" name="user[login]" value={@form[:username].value} />
        <input type="hidden" name="user[remember_me]" value="true" />
        <.button variant="primary" class="mt-2 w-full" phx-disable-with="Creating account…">Sign up</.button>
      </.form>
      <:footer>
        <p class="text-muted">
          Have an account?
          <.link navigate={~p"/accounts/login"} class="font-semibold text-action">Log in</.link>
        </p>
      </:footer>
    </Layouts.auth>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    changeset = Accounts.change_user_registration(%User{}, %{}, validate_unique: false)

    {:ok,
     socket |> assign(page_title: "Sign up", trigger_submit: false) |> assign_form(changeset)}
  end

  @impl true
  def handle_event("save", %{"user" => params}, socket) do
    case Accounts.register_user(params) do
      {:ok, _user} ->
        changeset = Accounts.change_user_registration(%User{}, params)
        {:noreply, socket |> assign(trigger_submit: true) |> assign_form(changeset)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("validate", %{"user" => params}, socket) do
    changeset = Accounts.change_user_registration(%User{}, params, validate_unique: false)
    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  defp assign_form(socket, changeset), do: assign(socket, form: to_form(changeset, as: "user"))
end
