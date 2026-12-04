# SQLite allows a single writer and each sandboxed test holds an open
# transaction, so tests run one at a time.
ExUnit.start(max_cases: 1)
Ecto.Adapters.SQL.Sandbox.mode(Aperture.Repo, :manual)
