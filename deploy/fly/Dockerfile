# The public demo server on Fly.io (tinroll-demo.fly.dev), for App Review and anyone
# trying Tinroll against a real server. Build from the repository root:
#   fly deploy . --config deploy/fly/fly.toml --dockerfile deploy/fly/Dockerfile --ha=false
# The build stage matches deploy/Dockerfile.build, the VPS release build.
ARG BUILDER_IMAGE=hexpm/elixir:1.20.5-erlang-29.1.3-ubuntu-resolute-20261123
ARG RUNNER_IMAGE=ubuntu:resolute-20261123

FROM ${BUILDER_IMAGE} AS build
RUN apt-get update -y && apt-get install -y build-essential git curl ca-certificates \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod
ENV ERL_FLAGS="+JMsingle true"
RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod
RUN mkdir config
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile

COPY priv priv
COPY lib lib
COPY assets assets
RUN mix compile
RUN mix assets.setup && mix assets.deploy
COPY config/runtime.exs config/
COPY rel rel
RUN mix release

FROM ${RUNNER_IMAGE}
# ffmpeg makes video posters and the seed's reel; fonts draw the seed's picture labels.
RUN apt-get update -y \
    && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales \
       ca-certificates ffmpeg fontconfig fonts-dejavu-core \
    && apt-get clean && rm -rf /var/lib/apt/lists/* \
    && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen
ENV LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_ALL=en_US.UTF-8
# fontconfig wants a writable cache; the app user has no home to write to.
ENV XDG_CACHE_HOME=/tmp/cache

WORKDIR /app
RUN useradd --system --home /app aperture && mkdir /data && chown aperture /data
COPY --from=build --chown=aperture /app/_build/prod/rel/aperture ./
COPY --chmod=755 deploy/fly/start.sh ./start.sh
USER aperture
CMD ["/app/start.sh"]
