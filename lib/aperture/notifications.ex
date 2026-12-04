defmodule Aperture.Notifications do
  @moduledoc """
  Activity notifications (likes, comments, follows, mentions...). New
  notifications are broadcast on `"notifications:<user_id>"`.
  """

  import Ecto.Query, warn: false

  alias Aperture.Repo
  alias Aperture.Notifications.Notification
  alias Aperture.Accounts.User

  def topic(user_id), do: "notifications:#{user_id}"

  def subscribe(%User{id: id}), do: Phoenix.PubSub.subscribe(Aperture.PubSub, topic(id))

  @doc """
  Records a notification for `user_id` caused by `actor_id`. No-op when the
  actor is the recipient or either has blocked the other.
  """
  def notify(user_id, actor_id, type, attrs \\ %{})
  def notify(id, id, _type, _attrs), do: :skip

  def notify(user_id, actor_id, type, attrs) when type in unquote(Notification.types()) do
    if Aperture.Social.blocked_between?(user_id, actor_id) do
      :skip
    else
      result =
        %Notification{
          user_id: user_id,
          actor_id: actor_id,
          type: type,
          post_id: attrs[:post_id],
          comment_id: attrs[:comment_id],
          story_id: attrs[:story_id]
        }
        |> Repo.insert()

      with {:ok, n} <- result do
        Phoenix.PubSub.broadcast(Aperture.PubSub, topic(user_id), {:notification, n})
      end

      result
    end
  end

  @doc "Deletes notifications previously created for an action that was undone."
  def retract(user_id, actor_id, types, attrs \\ %{}) do
    query =
      from n in Notification,
        where: n.user_id == ^user_id and n.actor_id == ^actor_id and n.type in ^List.wrap(types)

    query = if attrs[:post_id], do: where(query, [n], n.post_id == ^attrs[:post_id]), else: query

    query =
      if attrs[:comment_id],
        do: where(query, [n], n.comment_id == ^attrs[:comment_id]),
        else: query

    Repo.delete_all(query)
    :ok
  end

  def list_notifications(%User{id: id}, opts \\ []) do
    limit = min(Keyword.get(opts, :limit, 50), 200)

    query =
      from n in Notification,
        where: n.user_id == ^id,
        order_by: [desc: n.inserted_at, desc: n.id],
        limit: ^limit,
        preload: [:actor, :comment, :story, post: :media]

    query =
      case Keyword.get(opts, :before_id) do
        nil -> query
        before -> where(query, [n], n.id < ^before)
      end

    query =
      if Keyword.get(opts, :unread_only), do: where(query, [n], is_nil(n.read_at)), else: query

    Repo.all(query)
  end

  def unread_count(%User{id: id}) do
    Repo.aggregate(from(n in Notification, where: n.user_id == ^id and is_nil(n.read_at)), :count)
  end

  def mark_all_read(%User{id: id}) do
    {count, _} =
      from(n in Notification, where: n.user_id == ^id and is_nil(n.read_at))
      |> Repo.update_all(set: [read_at: DateTime.utc_now()])

    Phoenix.PubSub.broadcast(Aperture.PubSub, topic(id), :notifications_read)
    {:ok, count}
  end

  @doc "A short human sentence describing the notification."
  def describe(%Notification{type: type} = n) do
    case type do
      "like" ->
        "liked your #{post_word(n)}."

      "comment" ->
        "commented: #{snippet(n)}"

      "reply" ->
        "replied to your comment: #{snippet(n)}"

      "comment_like" ->
        "liked your comment: #{snippet(n)}"

      "mention" ->
        if n.comment_id,
          do: "mentioned you in a comment: #{snippet(n)}",
          else: "mentioned you in a #{post_word(n)}."

      "tag" ->
        "tagged you in a #{post_word(n)}."

      "follow" ->
        "started following you."

      "follow_request" ->
        "requested to follow you."

      "follow_accept" ->
        "accepted your follow request."

      "story_reaction" ->
        "reacted to your story."

      _ ->
        type
    end
  end

  defp post_word(%{post: %{kind: "reel"}}), do: "reel"
  defp post_word(_), do: "post"

  defp snippet(%{comment: %{body: body}}) when is_binary(body), do: String.slice(body, 0, 80)
  defp snippet(_), do: ""
end
