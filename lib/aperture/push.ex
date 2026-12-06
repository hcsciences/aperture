defmodule Aperture.Push do
  @moduledoc """
  Push notifications to the Tinroll app.

  Apple only delivers notifications sent with the app developer's key, which a
  self-hosted server doesn't have, so they go through a relay that does (see
  `ApertureWeb.PushRelayController`). To keep the relay and Apple from reading
  them, each notification is encrypted on this server with a key the app made
  and registered along with its device token (AES-256-GCM). Apple delivers a
  generic "New activity" alert carrying the ciphertext; the app's notification
  extension decrypts it and shows the real text.

  Configure the relay with `:push_relay_url` (`PUSH_RELAY_URL`); nil turns push
  off. Sending happens in the background and never fails the caller.
  """
  import Ecto.Query
  require Logger

  alias Aperture.{Messaging, Notifications, Repo}
  alias Aperture.Accounts.User
  alias Aperture.Push.Subscription

  @aad "tinroll-push-v1"

  ## Subscriptions

  @doc """
  Registers (or updates) the device a signed-in app is on. `attrs`: `token`
  (hex), `environment` (`"production"` or `"sandbox"`), `key` (32 raw bytes).
  A token moves to this sign-in if another had it.
  """
  def subscribe(%User{} = user, %{id: grant_id}, attrs) do
    Repo.transact(fn ->
      token = attrs |> Map.get("token", "") |> to_string() |> String.downcase()

      Repo.delete_all(
        from s in Subscription, where: s.token == ^token and s.device_grant_id != ^grant_id
      )

      (Repo.get_by(Subscription, device_grant_id: grant_id) ||
         %Subscription{user_id: user.id, device_grant_id: grant_id})
      |> Subscription.changeset(attrs)
      |> Ecto.Changeset.put_change(:last_error, nil)
      |> Repo.insert_or_update()
    end)
  end

  def unsubscribe(%{id: grant_id}) do
    Repo.delete_all(from s in Subscription, where: s.device_grant_id == ^grant_id)
    :ok
  end

  ## Sending

  @doc "Pushes a new activity notification to its recipient's devices."
  def notification(%Notifications.Notification{} = n) do
    async(fn ->
      n = Repo.preload(n, [:actor, :post])

      deliver(n.user_id, %{
        "title" => n.actor && n.actor.username,
        "body" => Notifications.describe(n),
        "kind" => n.type,
        "post_id" => n.post_id,
        "username" => n.actor && n.actor.username,
        "thread" => "activity"
      })
    end)
  end

  @doc "Pushes a new message to everyone else in its conversation."
  def message(%Messaging.Message{} = msg, recipients) do
    async(fn ->
      msg = Repo.preload(msg, :sender)

      body =
        cond do
          msg.body not in [nil, ""] -> msg.body
          msg.shared_post_id -> "Shared a post"
          msg.media_id -> "Sent a photo"
          true -> "Sent a message"
        end

      for %User{id: uid} <- recipients, uid != msg.sender_id do
        deliver(uid, %{
          "title" => msg.sender.username,
          "body" => String.slice(body, 0, 300),
          "kind" => "message",
          "conversation_id" => msg.conversation_id,
          "username" => msg.sender.username,
          "thread" => "conversation-#{msg.conversation_id}"
        })
      end
    end)
  end

  defp async(fun) do
    if relay_url() do
      if Application.get_env(:aperture, :push_sync, false),
        do: fun.(),
        else: Task.Supervisor.start_child(Aperture.TaskSupervisor, fun)
    end

    :ok
  end

  defp deliver(user_id, content) do
    subs =
      Repo.all(
        from s in Subscription,
          join: g in assoc(s, :device_grant),
          where: s.user_id == ^user_id and is_nil(g.revoked_at)
      )

    if subs != [] do
      user = Repo.get!(User, user_id)
      badge = Notifications.unread_count(user) + Messaging.unread_count(user)
      content = content |> Map.put("badge", badge) |> Map.reject(fn {_, v} -> is_nil(v) end)
      Enum.each(subs, &send_one(&1, content))
    end
  end

  defp send_one(%Subscription{} = sub, content) do
    body = %{
      token: sub.token,
      environment: sub.environment,
      payload: encrypt(Jason.encode!(content), sub.key),
      thread: content["thread"]
    }

    # One retry, a moment later, if the relay timed out, couldn't be reached or answered
    # 502-504: the demo machine that hosts it stops when idle and takes a few seconds to
    # start. (Req skips POSTs unless told; a retry may at worst show one notification twice.)
    case Req.post(
           relay_url(),
           [
             json: body,
             retry: &retry?/2,
             max_retries: 1,
             retry_delay: Application.get_env(:aperture, :push_retry_delay_ms, 2_000),
             retry_log_level: false,
             receive_timeout: 15_000
           ] ++ req_options()
         ) do
      {:ok, %{status: 200}} ->
        :ok

      {:ok, %{status: 410}} ->
        # Apple says the app was deleted or turned notifications off.
        Repo.delete(sub)

      {:ok, %{status: status, body: resp}} ->
        note(sub, "relay #{status}: #{inspect(resp) |> String.slice(0, 200)}")

      {:error, error} ->
        note(sub, "relay unreachable: #{Exception.message(error) |> String.slice(0, 200)}")
    end
  end

  defp retry?(_request, %Req.Response{status: status}), do: status in [502, 503, 504]
  defp retry?(_request, %Req.TransportError{}), do: true
  defp retry?(_request, _), do: false

  defp note(sub, message) do
    Logger.warning("push: #{message}")
    sub |> Ecto.Changeset.change(last_error: message) |> Repo.update()
  end

  @doc """
  Encrypts with AES-256-GCM. The result is base64 of nonce (12 bytes),
  ciphertext and tag (16 bytes): CryptoKit's `AES.GCM.SealedBox(combined:)`.
  """
  def encrypt(plaintext, key) when byte_size(key) == 32 do
    nonce = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, plaintext, @aad, true)

    Base.encode64(nonce <> ciphertext <> tag)
  end

  @doc false
  def decrypt(encoded, key) do
    <<nonce::binary-12, rest::binary>> = Base.decode64!(encoded)
    size = byte_size(rest) - 16
    <<ciphertext::binary-size(^size), tag::binary-16>> = rest
    :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, ciphertext, @aad, tag, false)
  end

  defp relay_url, do: Application.get_env(:aperture, :push_relay_url)
  defp req_options, do: Application.get_env(:aperture, :push_req_options, [])
end
