defmodule Aperture.AccountsTest do
  use Aperture.DataCase, async: true

  import Aperture.AccountsFixtures

  alias Aperture.Accounts
  alias Aperture.Accounts.{Scope, User, UserToken}

  describe "register_user/1" do
    test "creates a confirmed user with a username" do
      {:ok, user} =
        Accounts.register_user(
          valid_user_attributes(username: "Maya.Film", account_type: "creator")
        )

      assert user.username == "Maya.Film"
      assert user.account_type == "creator"
      assert user.confirmed_at
      assert is_nil(user.password)
    end

    test "requires username, email and password" do
      {:error, cs} = Accounts.register_user(%{})
      errors = errors_on(cs)
      assert errors.username
      assert errors.email
      assert errors.password
    end

    test "validates the username format and reserved words" do
      for bad <- ["a", "has space", ".dot", "dot.", "two..dots", "explore", "api"] do
        {:error, cs} = Accounts.register_user(valid_user_attributes(username: bad))
        assert errors_on(cs)[:username], "expected #{inspect(bad)} to be rejected"
      end
    end

    test "usernames are unique regardless of case" do
      user_fixture(username: "kai")
      {:error, cs} = Accounts.register_user(valid_user_attributes(username: "KAI"))
      assert "has already been taken" in errors_on(cs).username
    end

    test "strips a leading @" do
      user = user_fixture(username: "@river")
      assert user.username == "river"
    end
  end

  describe "get_user_by_login_and_password/2" do
    setup do
      %{user: user_fixture(username: "theo.lens", email: "theo@example.com")}
    end

    test "accepts a username or an email", %{user: user} do
      assert %User{id: id} =
               Accounts.get_user_by_login_and_password("theo.lens", valid_user_password())

      assert id == user.id

      assert %User{id: ^id} =
               Accounts.get_user_by_login_and_password("@THEO.LENS", valid_user_password())

      assert %User{id: ^id} =
               Accounts.get_user_by_login_and_password("theo@example.com", valid_user_password())
    end

    test "rejects a wrong password" do
      refute Accounts.get_user_by_login_and_password("theo.lens", "not the password")
      refute Accounts.get_user_by_login_and_password("nobody", valid_user_password())
    end
  end

  describe "profiles" do
    test "update_user_profile/2 changes profile fields" do
      user = user_fixture()

      {:ok, user} =
        Accounts.update_user_profile(user, %{
          "bio" => "Hello",
          "pronouns" => "they/them",
          "website" => "https://example.com"
        })

      assert user.bio == "Hello"
      assert user.pronouns == "they/them"
    end

    test "going public accepts pending follow requests" do
      owner = user_fixture()
      {:ok, owner} = Accounts.update_user_profile(owner, %{"is_private" => true})
      fan = user_fixture()
      {:ok, follow} = Aperture.Social.follow(fan, owner)
      assert follow.status == "pending"

      {:ok, _} = Accounts.update_user_profile(owner, %{"is_private" => false})
      assert Aperture.Social.follow_status(fan, owner) == :following
    end

    test "search_users/2 matches username and name" do
      user_fixture(username: "juniper", name: "Juniper Hale")
      assert [%User{username: "juniper"}] = Accounts.search_users("hale")
      assert [%User{username: "juniper"}] = Accounts.search_users("JUNI")
    end
  end

  describe "API tokens" do
    test "create, verify and revoke" do
      user = user_fixture()

      {:ok, token} =
        Accounts.create_api_token(user, %{"name" => "agent", "scopes" => ["content:read"]})

      assert "apt_" <> _ = token.plaintext

      assert {:ok, %Scope{user: %User{id: id}, scopes: ["content:read"]}} =
               Accounts.verify_api_token(token.plaintext)

      assert id == user.id

      assert :error = Accounts.verify_api_token("apt_nope")
      assert [listed] = Accounts.list_api_tokens(user)
      refute listed.plaintext

      {:ok, _} = Accounts.revoke_api_token(user, token.id)
      assert :error = Accounts.verify_api_token(token.plaintext)
      assert [] = Accounts.list_api_tokens(user)
    end

    test "tokens need at least one valid scope and a supported lifetime" do
      user = user_fixture()
      assert {:error, cs} = Accounts.create_api_token(user, %{"name" => "none"})
      assert %{scopes: [_ | _]} = errors_on(cs)

      assert {:error, cs} =
               Accounts.create_api_token(user, %{"name" => "x", "scopes" => ["write"]})

      assert %{scopes: [_ | _]} = errors_on(cs)

      assert {:error, cs} =
               Accounts.create_api_token(user, %{
                 "name" => "x",
                 "scopes" => ["content:read"],
                 "expires_in_days" => "10000"
               })

      assert %{expires_at: [_ | _]} = errors_on(cs)

      {:ok, t} =
        Accounts.create_api_token(user, %{
          "name" => "week",
          "scopes" => ["content:read"],
          "expires_in_days" => "7"
        })

      assert DateTime.diff(t.expires_at, DateTime.utc_now(), :day) in 6..7
    end

    test "a token can't be revoked by someone else" do
      {:ok, token} =
        Accounts.create_api_token(user_fixture(), %{
          "name" => "agent",
          "scopes" => ["content:read"]
        })

      assert {:error, :not_found} = Accounts.revoke_api_token(user_fixture(), token.id)
    end
  end

  describe "sessions and passwords" do
    test "session tokens round-trip" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      assert {%User{id: id}, _} = Accounts.get_user_by_session_token(token)
      assert id == user.id
      Accounts.delete_user_session_token(token)
      refute Accounts.get_user_by_session_token(token)
    end

    test "sudo_mode?/2" do
      assert Accounts.sudo_mode?(%User{authenticated_at: DateTime.utc_now()})

      refute Accounts.sudo_mode?(%User{
               authenticated_at: DateTime.add(DateTime.utc_now(), -30, :minute)
             })

      refute Accounts.sudo_mode?(%User{})
    end

    test "update_user_password/2 expires all session tokens" do
      user = user_fixture()
      _ = Accounts.generate_user_session_token(user)

      {:ok, {user, expired}} =
        Accounts.update_user_password(user, %{password: "a brand new password"})

      assert length(expired) == 1
      refute Repo.get_by(UserToken, user_id: user.id)
      assert Accounts.get_user_by_login_and_password(user.username, "a brand new password")
    end

    test "update_user_email_now/2 changes the email" do
      user = user_fixture()
      {:ok, user} = Accounts.update_user_email_now(user, %{"email" => "new@example.com"})
      assert user.email == "new@example.com"
    end

    test "delete_user/1 removes the account" do
      user = user_fixture()
      {:ok, _} = Accounts.delete_user(user)
      refute Accounts.get_user(user.id)
    end
  end
end
