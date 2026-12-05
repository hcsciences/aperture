defmodule Aperture.RateLimit do
  @moduledoc """
  A small in-memory rate limiter (fixed windows in ETS), used to slow down
  password guessing, invite and setup-code guessing, and two-factor guessing.

  Counters live in memory, so they reset when the server restarts. That's fine
  for slowing guessing; it isn't meant as a permanent lockout.

      case RateLimit.hit({:login, :account, "maya"}, 10, :timer.minutes(15)) do
        :ok -> ...
        {:error, retry_after_ms} -> ...
      end
  """
  use GenServer

  @table __MODULE__
  @sweep :timer.minutes(5)

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Counts one attempt for `key`. Returns `:ok` while at most `limit` attempts
  were made in the current window of `window_ms`, else `{:error, retry_after_ms}`.
  """
  def hit(key, limit, window_ms) do
    if count(key, window_ms) <= limit,
      do: :ok,
      else: {:error, retry_after(window_ms)}
  end

  @doc """
  Counts one attempt for `key` and returns how many have been made in the
  current window, including this one. The increment is atomic, so parallel
  attempts each see a different count.
  """
  def count(key, window_ms) do
    now = System.monotonic_time(:millisecond)
    k = {key, div(now, window_ms)}
    :ets.update_counter(@table, k, {2, 1}, {k, 0, now + window_ms})
  end

  defp retry_after(window_ms) do
    now = System.monotonic_time(:millisecond)
    (div(now, window_ms) + 1) * window_ms - now
  end

  @doc """
  A rate-limit key for a client address. IPv6 addresses are grouped by /64,
  since one connection usually gets a whole /64 to pick addresses from.
  """
  def client_key({a, b, c, d}), do: {:ipv4, a, b, c, d}

  def client_key({0, 0, 0, 0, 0, 0xFFFF, ab, cd}),
    do: client_key({div(ab, 256), rem(ab, 256), div(cd, 256), rem(cd, 256)})

  def client_key({a, b, c, d, _, _, _, _}), do: {:ipv6, a, b, c, d}

  @doc "Whether `key` is currently over `limit`, without counting an attempt."
  def blocked?(key, limit, window_ms) do
    now = System.monotonic_time(:millisecond)
    k = {key, div(now, window_ms)}

    case :ets.lookup(@table, k) do
      [{^k, count, _}] -> count >= limit
      [] -> false
    end
  end

  @doc "Forgets all counters for `key` (for example after a successful sign-in)."
  def reset(key) do
    :ets.match_delete(@table, {{key, :_}, :_, :_})
    :ok
  end

  @doc "Clears everything (tests)."
  def reset_all, do: :ets.delete_all_objects(@table)

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    Process.send_after(self(), :sweep, @sweep)
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    now = System.monotonic_time(:millisecond)
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])
    Process.send_after(self(), :sweep, @sweep)
    {:noreply, state}
  end
end
