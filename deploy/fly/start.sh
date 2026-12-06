#!/bin/sh
# Starts the demo server. It throws away everything people did and seeds the demo again
# once a day (at the first start after 24 hours; the machine stops when idle), and also
# whenever a demo account is gone: App Review's "Delete account" really deletes one, and
# the next reviewer still needs to sign in.
set -eu

data=$(dirname "$DATABASE_PATH")
stamp="$data/seeded-at"

reset() {
  echo "demo: resetting to the seed data ($1)"
  rm -rf "$DATABASE_PATH" "$DATABASE_PATH-wal" "$DATABASE_PATH-shm" "$data/media"
  /app/bin/migrate
  env -u PHX_SERVER /app/bin/aperture eval 'Aperture.Release.seed_demo()'
  touch "$stamp"
}

if [ -z "$(find "$stamp" -mmin -1440 2>/dev/null)" ]; then
  reset "a day has passed"
else
  /app/bin/migrate
  if ! env -u PHX_SERVER /app/bin/aperture eval \
      'if Aperture.Release.demo_intact?(), do: :ok, else: System.halt(1)'; then
    reset "a demo account is missing"
  fi
fi

exec /app/bin/server
