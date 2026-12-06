defmodule Aperture.PushTest do
  # Changes application config (the relay and APNs), so not async.
  use ApertureWeb.ConnCase, async: false

  import Aperture.AccountsFixtures
  import Aperture.ContentFixtures

  alias Aperture.{Devices, Messaging, Posts, Push, Repo}
  alias Aperture.Push.Subscription

  @verifier "a-very-long-pkce-verifier-string-with-enough-entropy-1234567890"
  @token String.duplicate("ab", 32)

  defp app_token(user) do
    challenge = :crypto.hash(:sha256, @verifier) |> Base.url_encode64(padding: false)

    code =
      Devices.create_code(user, %{
        "code_challenge" => challenge,
        "redirect_uri" => "aperture://oauth",
        "device_name" => "iPhone"
      })

    {:ok, %{access_token: token}} = Devices.exchange_code(code, @verifier, "aperture://oauth")
    token
  end

  defp api(token) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("accept", "application/json")
  end

  setup do
    Application.put_env(:aperture, :push_relay_url, "https://relay.test/relay/v1/push")
    Application.put_env(:aperture, :push_req_options, plug: {Req.Test, Aperture.Push})
    Application.put_env(:aperture, :push_sync, true)
    Application.put_env(:aperture, :push_retry_delay_ms, 0)

    on_exit(fn ->
      Application.delete_env(:aperture, :push_retry_delay_ms)
      Application.put_env(:aperture, :push_relay_url, nil)
      Application.delete_env(:aperture, :push_req_options)
      Application.delete_env(:aperture, :push_sync)
    end)

    me = user_fixture(username: "pushme")
    fan = user_fixture(username: "fan")
    key = :crypto.strong_rand_bytes(32)
    token = app_token(me)

    assert %{"enabled" => true} =
             api(token)
             |> put("/api/v1/me/push", %{
               token: @token,
               environment: "sandbox",
               key: Base.encode64(key)
             })
             |> json_response(200)

    %{me: me, fan: fan, key: key, token: token}
  end

  defp capture_relay(status \\ 200) do
    test = self()

    Req.Test.stub(Aperture.Push, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:relayed, Jason.decode!(body)})
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(%{ok: status == 200})
    end)
  end

  test "a like is pushed, encrypted with the device's key", %{me: me, fan: fan, key: key} do
    capture_relay()
    post = post_fixture(me)
    {:ok, _} = Posts.like_post(fan, post)

    assert_receive {:relayed,
                    %{"token" => @token, "environment" => "sandbox", "payload" => sealed}}

    refute sealed =~ "fan"

    content = sealed |> Push.decrypt(key) |> Jason.decode!()
    assert %{"title" => "fan", "kind" => "like", "badge" => 1} = content
    assert content["post_id"] == post.id
    assert content["body"] =~ "liked your"
  end

  test "a message is pushed to the others in the conversation", %{me: me, fan: fan, key: key} do
    capture_relay()
    {:ok, convo} = Messaging.get_or_create_direct(fan, me)
    {:ok, _} = Messaging.send_message(fan, convo, %{"body" => "Coffee?"})

    assert_receive {:relayed, %{"payload" => sealed, "thread" => "conversation-" <> _}}

    assert %{"body" => "Coffee?", "kind" => "message", "username" => "fan"} =
             sealed |> Push.decrypt(key) |> Jason.decode!()
  end

  test "a relay that times out (a machine starting) gets one retry", %{me: me, fan: fan} do
    test = self()
    Req.Test.expect(Aperture.Push, &Req.Test.transport_error(&1, :timeout))

    Req.Test.expect(Aperture.Push, fn conn ->
      send(test, :relayed_on_retry)
      Req.Test.json(conn, %{ok: true})
    end)

    {:ok, _} = Posts.like_post(fan, post_fixture(me))
    assert_receive :relayed_on_retry
    assert [%Subscription{last_error: nil}] = Repo.all(Subscription)
  end

  test "Apple saying the token is gone forgets it", %{me: me, fan: fan} do
    capture_relay(410)
    {:ok, _} = Posts.like_post(fan, post_fixture(me))
    assert_receive {:relayed, _}
    assert Repo.all(Subscription) == []
  end

  test "signing the device out stops pushes", %{me: me, fan: fan, token: token} do
    capture_relay()
    build_conn() |> post("/oauth/revoke", %{token: token})
    {:ok, _} = Posts.like_post(fan, post_fixture(me))
    refute_receive {:relayed, _}
  end

  test "turning it off from the app", %{me: me, fan: fan, token: token} do
    capture_relay()
    api(token) |> delete("/api/v1/me/push") |> json_response(200)
    {:ok, _} = Posts.like_post(fan, post_fixture(me))
    refute_receive {:relayed, _}
  end

  test "agent tokens can't register", %{me: me} do
    {:ok, t} =
      Aperture.Accounts.create_api_token(me, %{
        "name" => "agent",
        "scopes" => Aperture.Accounts.ApiToken.valid_scopes()
      })

    assert %{"error" => _} =
             api(t.plaintext)
             |> put("/api/v1/me/push", %{token: @token, key: Base.encode64(<<0::256>>)})
             |> json_response(422)
  end

  test "a bad key or token is refused", %{token: token} do
    assert %{"error" => _} =
             api(token)
             |> put("/api/v1/me/push", %{token: "nothex", key: Base.encode64(<<0::256>>)})
             |> json_response(422)

    assert %{"error" => _} =
             api(token)
             |> put("/api/v1/me/push", %{token: @token, key: Base.encode64("short")})
             |> json_response(422)
  end

  describe "the relay" do
    setup do
      key = :public_key.generate_key({:namedCurve, :secp256r1})
      pem = :public_key.pem_encode([:public_key.pem_entry_encode(:ECPrivateKey, key)])

      Application.put_env(:aperture, :apns,
        key_p8: pem,
        key_id: "KEY123",
        team_id: "TEAM456",
        topic: "com.hcsciences.tinroll"
      )

      Application.put_env(:aperture, :apns_req_options, plug: {Req.Test, Aperture.Push.APNs})
      :persistent_term.erase({Aperture.Push.APNs, :jwt})

      on_exit(fn ->
        Application.delete_env(:aperture, :apns)
        Application.delete_env(:aperture, :apns_req_options)
        :persistent_term.erase({Aperture.Push.APNs, :jwt})
      end)

      %{ec_key: key}
    end

    defp relay(body), do: build_conn() |> post("/relay/v1/push", body)

    test "hands the ciphertext to Apple behind a generic alert, signed with the key", %{
      ec_key: key
    } do
      test = self()

      Req.Test.stub(Aperture.Push.APNs, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:apns, conn.request_path, Map.new(conn.req_headers), Jason.decode!(body)})
        Req.Test.json(conn, %{})
      end)

      payload = Base.encode64("sealed")

      assert %{"ok" => true} =
               relay(%{
                 token: @token,
                 environment: "sandbox",
                 payload: payload,
                 thread: "activity"
               })
               |> json_response(200)

      assert_receive {:apns, path, headers, body}
      assert path == "/3/device/" <> @token
      assert headers["apns-topic"] == "com.hcsciences.tinroll"
      assert %{"aps" => %{"alert" => %{"body" => "New activity"}, "mutable-content" => 1}} = body
      assert body["e"] == payload

      # The JWT verifies with the key's public half.
      "bearer " <> jwt = headers["authorization"]
      [h, c, sig] = String.split(jwt, ".")

      assert %{"kid" => "KEY123", "alg" => "ES256"} =
               h |> Base.url_decode64!(padding: false) |> Jason.decode!()

      assert %{"iss" => "TEAM456"} = c |> Base.url_decode64!(padding: false) |> Jason.decode!()
      <<r::unsigned-big-256, s::unsigned-big-256>> = Base.url_decode64!(sig, padding: false)
      der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})
      {:ECPrivateKey, _, _, params, public, _} = key
      assert :public_key.verify(h <> "." <> c, :sha256, der, {{:ECPoint, public}, params})
    end

    test "tells the server when Apple no longer knows the token" do
      Req.Test.stub(Aperture.Push.APNs, fn conn ->
        conn |> Plug.Conn.put_status(410) |> Req.Test.json(%{reason: "Unregistered"})
      end)

      assert relay(%{token: @token, environment: "production", payload: Base.encode64("x")})
             |> json_response(410)
    end

    test "refuses what isn't a notification" do
      assert relay(%{token: "zz", environment: "production", payload: "x"}) |> json_response(400)

      assert relay(%{
               token: @token,
               environment: "production",
               payload: Base.encode64(:crypto.strong_rand_bytes(4000))
             })
             |> json_response(400)
    end

    test "is closed where there's no Apple key" do
      Application.delete_env(:aperture, :apns)

      assert relay(%{token: @token, environment: "production", payload: Base.encode64("x")})
             |> json_response(404)
    end
  end
end
