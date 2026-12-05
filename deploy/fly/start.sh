#!/bin/sh
# Starts the demo server. Once a day (at the first start after 24 hours; the machine
# stops when idle) it throws away everything people did and seeds the demo again.
set -eu

data=$(dirname "$DATABASE_PATH")
stamp="$data/seeded-at"

if [ -z "$(find "$stamp" -mmin -1440 2>/dev/null)" ]; then
  echo "demo: resetting to the seed data"
  rm -rf "$DATABASE_PATH" "$DATABASE_PATH-wal" "$DATABASE_PATH-shm" "$data/media"
  /app/bin/migrate
  env -u PHX_SERVER /app/bin/aperture eval 'Aperture.Release.seed_demo()'
  touch "$stamp"
else
  /app/bin/migrate
fi

exec /app/bin/server
