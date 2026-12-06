defmodule ApertureWeb.Router do
  use ApertureWeb, :router

  import ApertureWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ApertureWeb.Layouts, :root}
    plug :protect_from_forgery
    # A baseline policy; SecurityHeaders replaces it with one that also names
    # this server's WebSocket address, and adds HSTS.
    plug :put_secure_browser_headers, %{
      "content-security-policy" =>
        "default-src 'self'; script-src 'self'; object-src 'none'; base-uri 'self'; frame-ancestors 'none'"
    }

    plug ApertureWeb.Plugs.SecurityHeaders
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Uploaded media: a session cookie or a bearer token identifies the viewer,
  # and every request is checked (see MediaController).
  pipeline :media do
    plug :fetch_session
    # Media is GET only; this is a no-op for GET but keeps the pipeline safe if
    # that ever changes.
    plug :protect_from_forgery
    plug :fetch_current_scope_for_user
    plug ApertureWeb.Plugs.OptionalBearer
  end

  pipeline :api_auth do
    plug ApertureWeb.Plugs.ApiAuth
  end

  scope "/media", ApertureWeb do
    pipe_through :media
    get "/*path", MediaController, :show
  end

  # ── Agent interfaces ──────────────────────────────────────────────────
  scope "/api/v1", ApertureWeb do
    pipe_through :api
    get "/openapi.json", ApiController, :openapi
    # Public facts the apps read before signing in.
    get "/server", OAuthController, :server_info
  end

  # App sign-in (see Aperture.Devices). The token endpoints take no session or
  # CSRF token: the app proves itself with the code and its PKCE verifier, or
  # with a refresh token.
  scope "/oauth", ApertureWeb do
    pipe_through :api
    post "/token", OAuthController, :token
    post "/revoke", OAuthController, :revoke
  end

  # The push relay (HC Sciences' server only; 404 elsewhere). Aperture servers
  # post encrypted notifications here for Apple to deliver; see Aperture.Push.
  scope "/relay/v1", ApertureWeb do
    pipe_through :api
    post "/push", PushRelayController, :create
  end

  scope "/api/v1", ApertureWeb do
    pipe_through [:api, :api_auth]
    match :*, "/*path", ApiController, :dispatch
  end

  scope "/mcp", ApertureWeb do
    pipe_through [:api, :api_auth]
    post "/", McpController, :handle
    get "/", McpController, :stream
    delete "/", McpController, :terminate
  end

  scope "/", ApertureWeb do
    get "/llms.txt", DocsController, :llms
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:aperture, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ApertureWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", ApertureWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    live_session :redirect_if_user_is_authenticated,
      on_mount: [{ApertureWeb.UserAuth, :redirect_if_authenticated}] do
      live "/accounts/signup", UserLive.Registration, :new
    end
  end

  scope "/", ApertureWeb do
    pipe_through [:browser]

    # Also used to re-authenticate ("sudo mode") before sensitive changes.
    live_session :login, on_mount: [{ApertureWeb.UserAuth, :mount_current_scope}] do
      live "/accounts/login", UserLive.Login, :new
      live "/accounts/login/verify", UserLive.TwoFactorVerify, :new
      live "/accounts/reset/:token", UserLive.ResetPassword, :edit
    end
  end

  scope "/", ApertureWeb do
    pipe_through [:browser]

    post "/users/log-in", UserSessionController, :create
    post "/users/log-in/verify", UserSessionController, :verify
    delete "/users/log-out", UserSessionController, :delete
  end

  scope "/", ApertureWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{ApertureWeb.UserAuth, :require_authenticated}, ApertureWeb.Live.Nav] do
      live "/create", CreateLive, :new
      live "/direct/inbox", DirectLive, :inbox
      live "/direct/new", DirectLive, :new
      live "/direct/t/:id", DirectLive, :thread
      live "/notifications", NotificationsLive, :index
      live "/saved", SavedLive, :index
      live "/saved/:collection_id", SavedLive, :collection
      live "/studio", StudioLive, :scheduled
      live "/studio/drafts", StudioLive, :drafts
      live "/studio/archive", StudioLive, :archive
      live "/studio/stories", StudioLive, :stories
      live "/studio/calendar", StudioLive, :calendar
      live "/p/:id/edit", EditPostLive, :edit
      live "/report/:type/:id", ReportLive, :new
      live "/accounts/edit", SettingsLive, :profile
      live "/accounts/privacy", SettingsLive, :privacy
      live "/accounts/close-friends", SettingsLive, :close_friends
      live "/accounts/blocked", SettingsLive, :blocked
      live "/accounts/api-tokens", SettingsLive, :api_tokens
      live "/accounts/security", UserLive.Settings, :edit
      live "/accounts/security/confirm-email/:token", UserLive.Settings, :confirm_email
      live "/admin", AdminLive, :members
      live "/admin/reports", AdminLive, :reports
      live "/admin/invites", AdminLive, :invites
      live "/admin/settings", AdminLive, :settings
    end

    post "/users/update-password", UserSessionController, :update_password

    # The browser half of app sign-in: needs a signed-in session, so the
    # password, two-step sign-in and passkeys all work as on the web.
    get "/oauth/authorize", OAuthController, :authorize
    post "/oauth/authorize", OAuthController, :decide
  end

  scope "/", ApertureWeb do
    pipe_through [:browser]

    get "/developers", DocsController, :index

    live_session :public,
      on_mount: [{ApertureWeb.UserAuth, :viewer}, ApertureWeb.Live.Nav] do
      live "/", HomeLive, :index
      live "/explore", ExploreLive, :index
      live "/explore/search", ExploreLive, :search
      live "/explore/tags/:tag", TagLive, :hashtag
      live "/explore/locations/:location", TagLive, :location
      live "/reels", ReelsLive, :index
      live "/reels/:id", ReelsLive, :show
      live "/p/:id", PostLive, :show
      live "/reel/:id", PostLive, :show
      live "/stories/highlights/:highlight_id", StoryLive, :highlight
      live "/stories/:username", StoryLive, :user
      live "/stories/:username/:story_id", StoryLive, :user
      live "/:username", ProfileLive, :posts
      live "/:username/reels", ProfileLive, :reels
      live "/:username/tagged", ProfileLive, :tagged
      live "/:username/followers", ProfileLive, :followers
      live "/:username/following", ProfileLive, :following
    end
  end
end
