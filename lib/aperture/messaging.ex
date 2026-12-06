defmodule Aperture.Messaging do
  @moduledoc """
  Direct messages: one-to-one and group conversations, shared posts, story
  replies and reactions. Realtime updates are broadcast on
  `"conversation:<id>"` and `"inbox:<user_id>"`.
  """

  import Ecto.Query, warn: false

  alias Aperture.Repo
  alias Aperture.Accounts.User
  alias Aperture.Messaging.{Conversation, Member, Message, Reaction}
  alias Aperture.Social

  def conversation_topic(id), do: "conversation:#{id}"
  def inbox_topic(user_id), do: "inbox:#{user_id}"

  def subscribe_conversation(id),
    do: Phoenix.PubSub.subscribe(Aperture.PubSub, conversation_topic(id))

  def subscribe_inbox(%User{id: id}),
    do: Phoenix.PubSub.subscribe(Aperture.PubSub, inbox_topic(id))

  @message_preloads [
    :sender,
    :reactions,
    story: [:media, :user],
    media: [],
    shared_post: [:user, :media]
  ]

  ## Conversations

  @doc "Finds or creates the one-to-one conversation between two users."
  def get_or_create_direct(%User{id: id}, %User{id: id}),
    do: {:error, "you can't message yourself"}

  def get_or_create_direct(%User{} = a, %User{} = b) do
    if Social.blocked_between?(a.id, b.id) do
      {:error, :blocked}
    else
      existing =
        from(c in Conversation,
          where: c.is_group == false,
          join: m1 in Member,
          on: m1.conversation_id == c.id and m1.user_id == ^a.id,
          join: m2 in Member,
          on: m2.conversation_id == c.id and m2.user_id == ^b.id,
          limit: 1
        )
        |> Repo.one()

      case existing do
        nil -> create_conversation([a, b], %{is_group: false})
        convo -> {:ok, convo}
      end
    end
  end

  @doc "Creates a group conversation."
  def create_group(%User{} = creator, others, title \\ nil) do
    members = Enum.uniq_by([creator | others], & &1.id)

    cond do
      length(members) < 3 -> {:error, "a group needs at least 3 people"}
      length(members) > 32 -> {:error, "a group can have at most 32 people"}
      true -> create_conversation(members, %{is_group: true, title: title})
    end
  end

  defp create_conversation(users, attrs) do
    Repo.transact(fn ->
      {:ok, convo} = Repo.insert(struct(Conversation, attrs))
      now = DateTime.utc_now()

      Repo.insert_all(
        Member,
        Enum.map(
          users,
          &%{conversation_id: convo.id, user_id: &1.id, inserted_at: now, updated_at: now}
        )
      )

      {:ok, convo}
    end)
  end

  def rename_group(%User{} = user, %Conversation{is_group: true} = convo, title) do
    if member?(convo, user),
      do:
        convo |> Ecto.Changeset.change(title: String.slice(title || "", 0, 80)) |> Repo.update(),
      else: {:error, :not_found}
  end

  def leave_conversation(%User{} = user, %Conversation{} = convo) do
    Repo.delete_all(
      from m in Member, where: m.conversation_id == ^convo.id and m.user_id == ^user.id
    )

    :ok
  end

  def member?(%Conversation{id: cid}, %User{id: uid}),
    do: Repo.exists?(from m in Member, where: m.conversation_id == ^cid and m.user_id == ^uid)

  @doc "A conversation the user belongs to, with members preloaded."
  def get_conversation(%User{} = user, id) do
    with {int, ""} <- Integer.parse(to_string(id)),
         %Conversation{} = convo <- Repo.get(Conversation, int),
         true <- member?(convo, user) do
      {:ok, Repo.preload(convo, :users)}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "The user's conversations, most recent activity first, with last message and unread flag."
  def list_conversations(%User{id: uid}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    rows =
      from(c in Conversation,
        join: m in Member,
        on: m.conversation_id == c.id and m.user_id == ^uid,
        order_by: [desc_nulls_last: c.last_message_at, desc: c.inserted_at],
        limit: ^limit,
        select: {c, m.last_read_at}
      )
      |> Repo.all()

    convos = rows |> Enum.map(&elem(&1, 0)) |> Repo.preload(:users)
    last_messages = last_messages(Enum.map(convos, & &1.id))

    Enum.zip_with(convos, rows, fn convo, {_, last_read} ->
      last = last_messages[convo.id]

      unread =
        not is_nil(last) and last.sender_id != uid and
          (is_nil(last_read) or DateTime.compare(last.inserted_at, last_read) == :gt)

      %{conversation: %{convo | unread: unread}, last_message: last}
    end)
  end

  defp last_messages([]), do: %{}

  defp last_messages(ids) do
    latest =
      from m in Message,
        where: m.conversation_id in ^ids,
        group_by: m.conversation_id,
        select: %{conversation_id: m.conversation_id, id: max(m.id)}

    from(m in Message, join: l in subquery(latest), on: l.id == m.id, preload: [:sender])
    |> Repo.all()
    |> Map.new(&{&1.conversation_id, &1})
  end

  @doc "Number of conversations with unread messages."
  def unread_count(%User{} = user) do
    user |> list_conversations(limit: 200) |> Enum.count(& &1.conversation.unread)
  end

  @doc "Other participants in a conversation, from the user's point of view."
  def other_users(%Conversation{users: users}, %User{id: uid}),
    do: Enum.reject(users, &(&1.id == uid))

  def display_title(%Conversation{title: t, is_group: true}, _user) when is_binary(t) and t != "",
    do: t

  def display_title(%Conversation{} = c, user) do
    case other_users(c, user) do
      [] -> "Just you"
      others -> Enum.map_join(others, ", ", & &1.username)
    end
  end

  ## Messages

  def list_messages(%Conversation{id: cid}, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    query =
      from m in Message,
        where: m.conversation_id == ^cid,
        order_by: [desc: m.id],
        limit: ^limit,
        preload: ^@message_preloads

    query =
      case opts[:before_id] do
        nil -> query
        before -> where(query, [m], m.id < ^before)
      end

    query |> Repo.all() |> Enum.reverse()
  end

  @doc """
  Sends a message. `attrs`: `body`, `shared_post_id`, `story_id`, `media_id`.
  """
  def send_message(%User{} = sender, %Conversation{} = convo, attrs) do
    attrs = Aperture.Posts.normalize_keys(attrs)
    convo = Repo.preload(convo, :users)

    cond do
      not member?(convo, sender) ->
        {:error, :not_found}

      not convo.is_group and
          Enum.any?(other_users(convo, sender), &Social.blocked_between?(&1.id, sender.id)) ->
        {:error, :blocked}

      true ->
        with {:ok, shared_post_id} <- validate_shared_post(sender, attrs["shared_post_id"]),
             {:ok, media_id} <- validate_media(sender, attrs["media_id"]) do
          message = %Message{
            conversation_id: convo.id,
            sender_id: sender.id,
            shared_post_id: shared_post_id,
            story_id: attrs["story_id"] && to_int(attrs["story_id"]),
            media_id: media_id
          }

          Repo.transact(fn ->
            with {:ok, msg} <- message |> Message.changeset(attrs) |> Repo.insert() do
              convo |> Ecto.Changeset.change(last_message_at: msg.inserted_at) |> Repo.update!()

              from(m in Member, where: m.conversation_id == ^convo.id and m.user_id == ^sender.id)
              |> Repo.update_all(set: [last_read_at: msg.inserted_at])

              {:ok, msg}
            end
          end)
          |> case do
            {:ok, msg} ->
              msg = Repo.preload(msg, @message_preloads)

              Phoenix.PubSub.broadcast(
                Aperture.PubSub,
                conversation_topic(convo.id),
                {:new_message, msg}
              )

              for u <- convo.users do
                Phoenix.PubSub.broadcast(
                  Aperture.PubSub,
                  inbox_topic(u.id),
                  {:inbox_updated, convo.id}
                )
              end

              Aperture.Push.message(msg, convo.users)
              {:ok, msg}

            error ->
              error
          end
        end
    end
  end

  @doc "Shares a post into a conversation (with an optional note)."
  def share_post(%User{} = sender, %Conversation{} = convo, post_id, note \\ nil) do
    send_message(sender, convo, %{"shared_post_id" => post_id, "body" => note})
  end

  defp validate_shared_post(_user, nil), do: {:ok, nil}

  defp validate_shared_post(user, id) do
    case Aperture.Posts.get_visible_post(user, id) do
      {:ok, post} -> {:ok, post.id}
      _ -> {:error, "post not found"}
    end
  end

  defp validate_media(_user, nil), do: {:ok, nil}

  defp validate_media(user, id) do
    case Aperture.Media.get_user_asset(user, id) do
      nil -> {:error, "media not found"}
      m -> {:ok, m.id}
    end
  end

  @doc "Unsends one of your own messages."
  def unsend_message(%User{id: uid}, %Message{sender_id: uid} = msg) do
    with {:ok, _} <- Repo.delete(msg) do
      Phoenix.PubSub.broadcast(
        Aperture.PubSub,
        conversation_topic(msg.conversation_id),
        {:message_deleted, msg.id}
      )

      {:ok, msg}
    end
  end

  def unsend_message(_, _), do: {:error, :forbidden}

  def get_message(id),
    do: Message |> Repo.get(id) |> then(&(&1 && Repo.preload(&1, @message_preloads)))

  @doc "Toggles a reaction on a message."
  def toggle_reaction(%User{} = user, %Message{} = msg, emoji \\ "❤️") do
    convo = Repo.get!(Conversation, msg.conversation_id)

    if member?(convo, user) do
      case Repo.get_by(Reaction, message_id: msg.id, user_id: user.id) do
        nil -> Repo.insert!(%Reaction{message_id: msg.id, user_id: user.id, emoji: emoji})
        %Reaction{emoji: ^emoji} = r -> Repo.delete!(r)
        r -> r |> Ecto.Changeset.change(emoji: emoji) |> Repo.update!()
      end

      msg = Repo.preload(msg, @message_preloads, force: true)

      Phoenix.PubSub.broadcast(
        Aperture.PubSub,
        conversation_topic(msg.conversation_id),
        {:message_updated, msg}
      )

      {:ok, msg}
    else
      {:error, :not_found}
    end
  end

  def mark_read(%User{} = user, %Conversation{} = convo) do
    from(m in Member, where: m.conversation_id == ^convo.id and m.user_id == ^user.id)
    |> Repo.update_all(set: [last_read_at: DateTime.utc_now()])

    Phoenix.PubSub.broadcast(Aperture.PubSub, inbox_topic(user.id), {:inbox_updated, convo.id})
    :ok
  end

  defp to_int(i) when is_integer(i), do: i
  defp to_int(s) when is_binary(s), do: String.to_integer(s)
end
