defmodule ApertureWeb.Live.Nav do
  @moduledoc """
  `on_mount` hook that keeps the navigation badges (unread notifications,
  unread conversations, scheduled posts) live via PubSub.
  """
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias Aperture.{Notifications, Messaging, Posts}

  # Views that also want the raw PubSub messages the nav consumes.
  @passthrough [ApertureWeb.DirectLive, ApertureWeb.NotificationsLive]

  def on_mount(:default, _params, _session, socket) do
    socket = assign(socket, :share_post, nil)

    case socket.assigns[:current_scope] do
      %{user: %{} = user} ->
        if connected?(socket) do
          Notifications.subscribe(user)
          Messaging.subscribe_inbox(user)
        end

        socket =
          socket
          |> assign(:nav, counts(user))
          |> attach_hook(:nav_counts, :handle_info, &handle_info/2)
          |> attach_hook(:nav_share, :handle_info, &share_info/2)

        {:cont, socket}

      _ ->
        {:cont, assign(socket, :nav, %{})}
    end
  end

  defp counts(user) do
    %{
      notifications: Notifications.unread_count(user),
      messages: Messaging.unread_count(user),
      scheduled: Posts.count_scheduled(user)
    }
  end

  defp handle_info({tag, _} = msg, socket) when tag in [:notification, :inbox_updated],
    do: refresh(msg, socket)

  defp handle_info(:notifications_read = msg, socket), do: refresh(msg, socket)
  defp handle_info(_msg, socket), do: {:cont, socket}

  defp refresh(_msg, socket) do
    socket = assign(socket, :nav, counts(socket.assigns.current_scope.user))
    if socket.view in @passthrough, do: {:cont, socket}, else: {:halt, socket}
  end

  defp share_info({:share_closed}, socket), do: {:halt, assign(socket, :share_post, nil)}

  defp share_info({:share_sent, n}, socket) do
    {:halt,
     socket
     |> assign(:share_post, nil)
     |> put_flash(:info, if(n == 1, do: "Sent.", else: "Sent to #{n} people."))}
  end

  defp share_info(_msg, socket), do: {:cont, socket}
end
