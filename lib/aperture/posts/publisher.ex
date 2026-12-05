defmodule Aperture.Posts.Publisher do
  @moduledoc """
  Periodic housekeeping:

    * every 30 seconds, delivers the side effects (mention/tag notifications,
      feed broadcasts) of scheduled posts whose display date has arrived;
    * every hour, removes uploaded media that was never attached to anything
      and activity log entries past their retention period.
  """
  use GenServer
  require Logger

  @tick :timer.seconds(30)
  @purge_every 120

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    schedule()
    {:ok, %{ticks: 0}}
  end

  @impl true
  def handle_info(:tick, %{ticks: ticks} = state) do
    safely(fn -> Aperture.Posts.deliver_due_publications() end)

    if rem(ticks, @purge_every) == 0 do
      safely(fn -> Aperture.Media.purge_orphans() end)
      safely(fn -> Aperture.Audit.prune() end)
      safely(fn -> Aperture.Devices.prune() end)
    end

    schedule()
    {:noreply, %{state | ticks: ticks + 1}}
  end

  defp schedule, do: Process.send_after(self(), :tick, @tick)

  defp safely(fun) do
    fun.()
  rescue
    e -> Logger.error("Publisher task failed: " <> Exception.format(:error, e, __STACKTRACE__))
  end
end
