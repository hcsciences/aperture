defmodule ApertureWeb.Live.PostActions do
  @moduledoc """
  Shared handlers for the post interactions rendered by `ApertureWeb.UI`
  (like, save, comment, share). LiveViews delegate `"post:*"` events here:

      def handle_event("post:" <> _ = event, params, socket),
        do: ApertureWeb.Live.PostActions.handle(event, params, socket)

  Updated posts are re-inserted into the `:posts` stream when present and
  into the `:post` assign when it holds the same post.
  """
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 3]

  alias Aperture.Posts

  def handle(event, %{"id" => id} = params, socket)
      when event in ~w(post:like post:unlike post:save post:unsave post:share) do
    with %{} = user <- current_user(socket),
         {:ok, post} <- Posts.get_visible_post(user, id) do
      case event do
        "post:like" ->
          Posts.like_post(user, post) |> refresh(socket, post.id)

        "post:unlike" ->
          if params["double_tap"],
            do: {:noreply, socket},
            else: Posts.unlike_post(user, post) |> refresh(socket, post.id)

        "post:save" ->
          Posts.save_post(user, post) |> refresh(socket, post.id)

        "post:unsave" ->
          Posts.unsave_post(user, post) |> refresh(socket, post.id)

        "post:share" ->
          {:noreply, assign(socket, :share_post, post)}
      end
    else
      nil -> {:noreply, push_navigate(socket, to: "/accounts/login")}
      _ -> {:noreply, put_flash(socket, :error, "That post is no longer available.")}
    end
  end

  def handle("post:comment", %{"post_id" => id, "body" => body}, socket) do
    with %{} = user <- current_user(socket),
         {:ok, post} <- Posts.get_visible_post(user, id),
         {:ok, _comment} <- Posts.add_comment(user, post, %{"body" => body}) do
      refresh({:ok, post}, socket, post.id)
    else
      nil -> {:noreply, push_navigate(socket, to: "/accounts/login")}
      {:error, %Ecto.Changeset{}} -> {:noreply, socket}
      {:error, msg} when is_binary(msg) -> {:noreply, put_flash(socket, :error, msg)}
      _ -> {:noreply, put_flash(socket, :error, "Couldn't add your comment.")}
    end
  end

  def handle(_event, _params, socket), do: {:noreply, socket}

  defp refresh({:ok, _}, socket, post_id) do
    user = current_user(socket)
    post = post_id |> Posts.get_post!() |> Posts.put_viewer_state(user)

    socket =
      if Map.has_key?(socket.assigns[:streams] || %{}, :posts),
        do: stream_insert(socket, :posts, post),
        else: socket

    socket =
      case socket.assigns[:post] do
        %{id: ^post_id} -> assign(socket, :post, post)
        _ -> socket
      end

    {:noreply, socket}
  end

  defp refresh({:error, msg}, socket, _) when is_binary(msg),
    do: {:noreply, put_flash(socket, :error, msg)}

  defp refresh(_, socket, _), do: {:noreply, socket}

  defp current_user(socket) do
    case socket.assigns[:current_scope] do
      %{user: user} -> user
      _ -> nil
    end
  end
end
