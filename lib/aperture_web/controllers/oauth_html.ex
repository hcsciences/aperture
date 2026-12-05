defmodule ApertureWeb.OAuthHTML do
  use ApertureWeb, :html

  def authorize(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <div id="oauth-consent">
        <div class="flex justify-center">
          <span class="grid size-16 place-items-center rounded-2xl bg-sunken">
            <.icon name="hero-device-phone-mobile" class="size-8" />
          </span>
        </div>
        <h1 class="mt-5 text-center text-2xl font-extrabold tracking-tight">
          Sign in to the Aperture app?
        </h1>
        <p class="mt-2 text-center text-sm text-muted">
          <span class="font-semibold text-ink">{@device_name}</span>
          will be signed in as <span class="font-semibold text-ink">@{@user.username}</span>
          and can do anything you can do here.
        </p>
        <ul class="mt-6 space-y-2 rounded-xl bg-sunken p-4 text-sm text-muted">
          <li class="flex gap-2">
            <.icon name="hero-check" class="mt-0.5 size-4 shrink-0" />
            You can sign it out at any time in Login and security.
          </li>
          <li class="flex gap-2">
            <.icon name="hero-check" class="mt-0.5 size-4 shrink-0" />
            The app never sees your password.
          </li>
        </ul>

        <.form for={%{}} as={:oauth} id="oauth-form" action={~p"/oauth/authorize"} class="mt-6">
          <input
            :for={{k, v} <- @oauth}
            type="hidden"
            name={"oauth[#{k}]"}
            value={v}
          />
          <.button
            id="oauth-allow"
            name="decision"
            value="allow"
            variant="primary"
            class="w-full"
          >
            Sign in
          </.button>
          <.button id="oauth-deny" name="decision" value="deny" class="mt-2 w-full">
            Cancel
          </.button>
        </.form>
      </div>
      <:footer>
        <p class="text-muted">
          Not you?
          <.link href={~p"/users/log-out"} method="delete" class="font-semibold text-ink">Log out</.link>
        </p>
      </:footer>
    </Layouts.auth>
    """
  end

  def error(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <div id="oauth-error" class="text-center">
        <h1 class="text-2xl font-extrabold tracking-tight">This sign-in link doesn't work</h1>
        <p class="mt-2 text-sm text-muted">
          Go back to the app and try signing in again. If it keeps happening, update the app.
        </p>
        <p class="mt-4 font-mono text-xs text-muted">{@reason}</p>
      </div>
    </Layouts.auth>
    """
  end
end
