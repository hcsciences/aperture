defmodule Aperture.AccountsFixtures do
  @moduledoc """
  Test helpers for creating entities via the `Aperture.Accounts` context.
  """

  import Ecto.Query

  alias Aperture.Accounts
  alias Aperture.Accounts.Scope

  def unique_user_email, do: "user#{System.unique_integer([:positive])}@example.com"
  def unique_username, do: "user#{System.unique_integer([:positive])}"
  def valid_user_password, do: "hello world!"

  def valid_user_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      email: unique_user_email(),
      username: unique_username(),
      password: valid_user_password()
    })
  end

  def user_fixture(attrs \\ %{}) do
    {role, attrs} = attrs |> Map.new() |> Map.pop(:role)

    {:ok, user} =
      attrs
      |> valid_user_attributes()
      |> Accounts.register_user(role: role)

    user
  end

  def user_scope_fixture do
    user = user_fixture()
    user_scope_fixture(user)
  end

  def user_scope_fixture(user), do: Scope.for_user(user)

  def extract_user_token(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end

  def override_token_authenticated_at(token, authenticated_at) when is_binary(token) do
    Aperture.Repo.update_all(
      from(t in Accounts.UserToken, where: t.token == ^Accounts.UserToken.hash(token)),
      set: [authenticated_at: authenticated_at]
    )
  end

  def offset_user_token(token, amount_to_add, unit) do
    dt = DateTime.add(DateTime.utc_now(:second), amount_to_add, unit)

    Aperture.Repo.update_all(
      from(ut in Accounts.UserToken, where: ut.token == ^Accounts.UserToken.hash(token)),
      set: [inserted_at: dt, authenticated_at: dt]
    )
  end
end
