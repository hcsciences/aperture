defmodule ApertureWeb.UserLive.Registration do
  use ApertureWeb, :live_view

  alias Aperture.Accounts
  alias Aperture.Accounts.User

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <%= case @gate do %>
        <% :closed -> %>
          <h1 class="text-2xl font-extrabold tracking-tight">Sign-up is closed</h1>
          <p class="mt-2 text-sm text-muted">
            This Aperture server isn't taking new accounts.
          </p>
        <% :invite_required -> %>
          <h1 class="text-2xl font-extrabold tracking-tight">Invite only</h1>
          <p class="mt-2 text-sm text-muted">
            New accounts on this server need an invite link from an admin. If you were sent one, open it
            again. Invite links work once and expire.
          </p>
        <% _ -> %>
          <h1 class="text-2xl font-extrabold tracking-tight">
            {if @gate == :setup, do: "Set up Aperture", else: "Create your account"}
          </h1>
          <p class="mt-1 text-sm text-muted">
            <%= if @gate == :setup do %>
              This is the first account on this server, so it becomes the admin. Enter the setup code
              printed in the server log.
            <% else %>
              Pick a username. You can change everything else later.
            <% end %>
          </p>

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
              :if={@gate == :setup}
              name="setup_code"
              id="setup_code"
              value={@setup_code}
              label="Setup code"
              autocomplete="off"
              spellcheck="false"
              autocapitalize="characters"
              required
              errors={@setup_error}
            />
            <input :if={@invite} type="hidden" name="invite" value={@invite} />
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
      <% end %>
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
  def mount(params, _session, socket) do
    changeset = Accounts.change_user_registration(%User{}, %{}, validate_unique: false)
    invite = params["invite"]

    {:ok,
     socket
     |> assign(
       page_title: "Sign up",
       trigger_submit: false,
       invite: invite,
       gate: gate(invite),
       setup_code: "",
       setup_error: []
     )
     |> assign_form(changeset)}
  end

  # What this visitor may do: :setup (first account), :invite (valid link),
  # :open, :invite_required or :closed.
  defp gate(invite) do
    cond do
      Aperture.Server.needs_setup?() -> :setup
      Aperture.Server.signup_mode() == "closed" -> :closed
      Accounts.get_usable_invite(invite) -> :invite
      Aperture.Server.signup_mode() == "open" -> :open
      true -> :invite_required
    end
  end

  @impl true
  def handle_event("save", %{"user" => params} = all, socket) do
    opts = [invite: socket.assigns.invite, setup_code: all["setup_code"]]

    case Accounts.sign_up(params, opts) do
      {:ok, _user} ->
        changeset = Accounts.change_user_registration(%User{}, params)
        {:noreply, socket |> assign(trigger_submit: true) |> assign_form(changeset)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket |> assign(setup_code: all["setup_code"] || "") |> assign_form(changeset)}

      {:error, :setup_code_required} ->
        {:noreply,
         socket
         |> assign(
           setup_code: all["setup_code"] || "",
           setup_error: ["That setup code isn't right."]
         )
         |> assign_form(
           Accounts.change_user_registration(%User{}, params, validate_unique: false)
         )}

      {:error, reason} when reason in [:invite_required, :signup_closed] ->
        {:noreply, assign(socket, gate: gate(socket.assigns.invite))}
    end
  end

  def handle_event("validate", %{"user" => params} = all, socket) do
    changeset = Accounts.change_user_registration(%User{}, params, validate_unique: false)

    {:noreply,
     socket
     |> assign(setup_code: all["setup_code"] || socket.assigns.setup_code)
     |> assign_form(Map.put(changeset, :action, :validate))}
  end

  defp assign_form(socket, changeset), do: assign(socket, form: to_form(changeset, as: "user"))
end
