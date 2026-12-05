defmodule ApertureWeb.UserLive.TwoFactorVerify do
  @moduledoc """
  The second step of signing in, for accounts with two-factor turned on. The
  password step leaves the account waiting in the session; this page checks a
  code, a recovery code or a passkey, then hands a short-lived signed proof to
  `UserSessionController.verify/2`, which starts the session.
  """
  use ApertureWeb, :live_view

  alias Aperture.{Accounts, RateLimit, TwoFactor}
  alias Aperture.Accounts.User

  @pending_max_age 600
  @attempts 5
  @window :timer.minutes(5)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-2xl font-extrabold tracking-tight">Two-step sign-in</h1>

      <%= if @mode == :code do %>
        <p class="mt-1 text-sm text-muted">
          <%= if @totp? do %>
            Enter the 6-digit code from your authenticator app.
          <% else %>
            Use your passkey to finish signing in.
          <% end %>
        </p>

        <.form :if={@totp?} for={@form} id="totp-form" phx-submit="verify_code" class="mt-6">
          <.input
            field={@form[:code]}
            label="Code"
            inputmode="numeric"
            autocomplete="one-time-code"
            pattern="[0-9 ]*"
            maxlength="8"
            required
            phx-mounted={JS.focus()}
          />
          <.button variant="primary" class="mt-2 w-full" phx-disable-with="Checking…">Verify</.button>
        </.form>

        <div :if={@passkeys?} class={[@totp? && "mt-4"]}>
          <p :if={@totp?} class="my-4 text-center text-xs text-muted">or</p>
          <.button id="passkey-signin" phx-hook="PasskeyAuth" class="w-full" type="button">
            <.icon name="hero-finger-print" class="size-5" /> Use a passkey
          </.button>
        </div>

        <button
          type="button"
          id="use-recovery"
          phx-click="mode"
          phx-value-mode="recovery"
          class="mt-6 w-full cursor-pointer text-center text-sm font-semibold text-muted hover:text-ink"
        >Lost your device? Use a recovery code</button>
      <% else %>
        <p class="mt-1 text-sm text-muted">
          Enter one of the recovery codes you saved when you turned on two-step sign-in. Each code works once.
        </p>
        <.form for={@form} id="recovery-form" phx-submit="verify_recovery" class="mt-6">
          <.input
            field={@form[:code]}
            label="Recovery code"
            autocomplete="off"
            spellcheck="false"
            autocapitalize="none"
            required
            phx-mounted={JS.focus()}
          />
          <.button variant="primary" class="mt-2 w-full" phx-disable-with="Checking…">Verify</.button>
        </.form>
        <button
          type="button"
          phx-click="mode"
          phx-value-mode="code"
          class="mt-6 w-full cursor-pointer text-center text-sm font-semibold text-muted hover:text-ink"
        >Back</button>
      <% end %>

      <%!-- After a successful check, the browser posts the proof to start the session. --%>
      <.form
        for={%{}}
        id="proof-form"
        action={~p"/users/log-in/verify"}
        method="post"
        phx-trigger-action={@proof != nil}
      >
        <input type="hidden" name="proof" value={@proof} />
      </.form>

      <:footer>
        <.link navigate={~p"/accounts/login"} class="text-muted hover:text-ink">Start over</.link>
      </:footer>
    </Layouts.auth>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    with %{"user_id" => uid, "at" => at} <- session["pending_2fa"],
         true <- System.system_time(:second) - at <= @pending_max_age,
         %User{} = user <- Accounts.get_user(uid),
         true <- User.two_factor?(user) do
      {:ok,
       socket
       |> assign(
         page_title: "Two-step sign-in",
         user: user,
         totp?: not is_nil(user.totp_enabled_at),
         passkeys?: Accounts.has_passkeys?(user),
         mode: :code,
         proof: nil,
         challenge: nil
       )
       |> assign_form()}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Sign in with your password first.")
         |> redirect(to: ~p"/accounts/login")}
    end
  end

  defp assign_form(socket), do: assign(socket, :form, to_form(%{"code" => ""}, as: :verify))

  @impl true
  def handle_event("mode", %{"mode" => mode}, socket) do
    {:noreply, socket |> assign(:mode, String.to_existing_atom(mode)) |> assign_form()}
  end

  def handle_event("verify_code", %{"verify" => %{"code" => code}}, socket) do
    attempt(socket, "totp", fn user -> TwoFactor.verify_totp(user, code) end)
  end

  def handle_event("verify_recovery", %{"verify" => %{"code" => code}}, socket) do
    attempt(socket, "recovery_code", fn user -> TwoFactor.use_recovery_code(user, code) end)
  end

  def handle_event("passkey_begin", _params, socket) do
    {challenge, options} = TwoFactor.authentication_challenge(socket.assigns.user)
    {:reply, %{options: options}, assign(socket, :challenge, challenge)}
  end

  def handle_event("passkey_finish", response, socket) do
    case socket.assigns.challenge do
      nil ->
        {:noreply, socket}

      challenge ->
        socket = assign(socket, :challenge, nil)

        attempt(socket, "passkey", fn user ->
          TwoFactor.verify_passkey(user, challenge, response)
        end)
    end
  end

  def handle_event("passkey_cancel", _params, socket) do
    {:noreply,
     socket |> assign(:challenge, nil) |> put_flash(:error, "The passkey check didn't finish.")}
  end

  defp attempt(socket, method, check) do
    user = socket.assigns.user

    case RateLimit.hit({:two_factor, user.id}, @attempts, @window) do
      :ok ->
        case check.(user) do
          :ok ->
            RateLimit.reset({:two_factor, user.id})

            proof =
              Phoenix.Token.sign(ApertureWeb.Endpoint, "2fa proof", %{
                "user_id" => user.id,
                "method" => method
              })

            {:noreply, assign(socket, :proof, proof)}

          :error ->
            Aperture.Audit.security(user, "second_factor_failed", metadata: %{method: method})

            {:noreply,
             socket
             |> assign_form()
             |> put_flash(:error, "That didn't work. Check it and try again.")}
        end

      {:error, _} ->
        Aperture.Audit.security(user, "second_factor_blocked", metadata: %{method: method})

        {:noreply,
         socket
         |> assign_form()
         |> put_flash(:error, "Too many tries. Wait 5 minutes, then try again.")}
    end
  end
end
