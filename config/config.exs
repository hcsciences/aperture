# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :aperture, :scopes,
  user: [
    default: true,
    module: Aperture.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: Aperture.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :aperture,
  ecto_repos: [Aperture.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
# HC Sciences' push relay (see Aperture.Push). It runs on the public demo server.
config :aperture, :push_relay_url, "https://tinroll-demo.fly.dev/relay/v1/push"

config :aperture, ApertureWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ApertureWeb.ErrorHTML, json: ApertureWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Aperture.PubSub,
  live_view: [signing_salt: "lJYUlDeC"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :aperture, Aperture.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  aperture: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  aperture: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Keep credentials and private content out of the logs.
config :phoenix, :filter_parameters, [
  "password",
  "secret",
  "token",
  "code",
  "setup_code",
  "invite",
  "proof",
  "data",
  "attestationObject",
  "clientDataJSON",
  "signature",
  "body",
  "caption"
]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
