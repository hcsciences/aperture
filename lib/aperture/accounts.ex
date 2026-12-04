defmodule Aperture.Accounts do
  @moduledoc """
  The Accounts context.
  """

  import Ecto.Query, warn: false
  alias Aperture.Repo

  alias Aperture.Accounts.{User, UserToken, UserNotifier, ApiToken, Scope}

  ## Database getters

  @doc """
  Gets a user by email.

  ## Examples

      iex> get_user_by_email("foo@example.com")
      %User{}

      iex> get_user_by_email("unknown@example.com")
      nil

  """
  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  @doc """
  Gets a user by email and password.

  ## Examples

      iex> get_user_by_email_and_password("foo@example.com", "correct_password")
      %User{}

      iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)
    if User.valid_password?(user, password), do: user
  end

  @doc """
  Gets a user by email *or* username and password.
  """
  def get_user_by_login_and_password(login, password)
      when is_binary(login) and is_binary(password) do
    login = login |> String.trim() |> String.trim_leading("@")

    user =
      if String.contains?(login, "@"),
        do: Repo.get_by(User, email: login),
        else: Repo.get_by(User, username: login)

    if User.valid_password?(user, password), do: user
  end

  @doc "Gets a user by username (case-insensitive)."
  def get_user_by_username(username) when is_binary(username) do
    Repo.get_by(User, username: String.trim_leading(username, "@"))
  end

  def get_user_by_username!(username) do
    Repo.get_by!(User, username: String.trim_leading(username, "@"))
  end

  def get_user(id), do: Repo.get(User, id)

  @doc "Fetches users by usernames, ignoring unknown names."
  def list_users_by_usernames(usernames) when is_list(usernames) do
    names = usernames |> Enum.map(&String.trim_leading(&1, "@")) |> Enum.uniq()
    if names == [], do: [], else: Repo.all(from u in User, where: u.username in ^names)
  end

  @doc "Searches users by username or display name."
  def search_users(query, limit \\ 20) do
    q = query |> String.trim() |> String.trim_leading("@")

    if q == "" do
      []
    else
      from(u in User,
        where:
          fragment("instr(lower(?), lower(?)) > 0", u.username, ^q) or
            fragment("instr(lower(coalesce(?, '')), lower(?)) > 0", u.name, ^q),
        order_by: [
          desc: fragment("instr(lower(?), lower(?)) = 1", u.username, ^q),
          desc: u.followers_count,
          asc: u.username
        ],
        limit: ^limit
      )
      |> Repo.all()
    end
  end

  @doc "Accounts with the most followers that the given user doesn't follow yet."
  def suggested_users(%User{id: id}, limit \\ 5) do
    following =
      from(f in Aperture.Social.Follow, where: f.follower_id == ^id, select: f.followee_id)

    from(u in User,
      where: u.id != ^id and u.id not in subquery(following),
      order_by: [desc: u.followers_count, desc: u.posts_count, desc: u.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Gets a single user.

  Raises `Ecto.NoResultsError` if the User does not exist.

  ## Examples

      iex> get_user!(123)
      %User{}

      iex> get_user!(456)
      ** (Ecto.NoResultsError)

  """
  def get_user!(id), do: Repo.get!(User, id)

  ## User registration

  @doc """
  Registers a user.

  ## Examples

      iex> register_user(%{field: value})
      {:ok, %User{}}

      iex> register_user(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def register_user(attrs) do
    # There is no outbound mail on a private tailnet deployment, so accounts are
    # confirmed at registration; the password is the credential.
    %User{confirmed_at: DateTime.utc_now(:second)}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  def change_user_registration(user, attrs \\ %{}, opts \\ []) do
    User.registration_changeset(user, attrs, opts ++ [hash_password: false])
  end

  ## Profile

  def change_user_profile(user, attrs \\ %{}, opts \\ []),
    do: User.profile_changeset(user, attrs, opts)

  def update_user_profile(%User{} = user, attrs) do
    previous_private = user.is_private

    with {:ok, user} <- user |> User.profile_changeset(attrs) |> Repo.update() do
      # Going public auto-approves pending follow requests, like Instagram.
      if previous_private and not user.is_private,
        do: Aperture.Social.accept_all_requests(user)

      {:ok, user}
    end
  end

  def update_user_avatar(%User{} = user, source) do
    with {:ok, path} <- Aperture.Media.store_avatar(user, source) do
      old = user.avatar_path
      result = user |> Ecto.Changeset.change(avatar_path: path) |> Repo.update()
      if old, do: File.rm(Path.join(Aperture.Media.root(), old))
      result
    end
  end

  def remove_user_avatar(%User{avatar_path: nil} = user), do: {:ok, user}

  def remove_user_avatar(%User{} = user) do
    File.rm(Path.join(Aperture.Media.root(), user.avatar_path))
    user |> Ecto.Changeset.change(avatar_path: nil) |> Repo.update()
  end

  ## API tokens

  @doc "Creates an API token. Returns `{:ok, token}` where `token.plaintext` is set once."
  def create_api_token(%User{} = user, attrs) do
    {_plain, token} = ApiToken.build(user)
    token |> ApiToken.changeset(attrs) |> Repo.insert()
  end

  def change_api_token(attrs \\ %{}), do: ApiToken.changeset(%ApiToken{}, attrs)

  def list_api_tokens(%User{id: user_id}) do
    from(t in ApiToken,
      where: t.user_id == ^user_id and is_nil(t.revoked_at),
      order_by: [desc: t.inserted_at]
    )
    |> Repo.all()
  end

  def revoke_api_token(%User{id: user_id}, token_id) do
    case Repo.get_by(ApiToken, id: token_id, user_id: user_id) do
      nil ->
        {:error, :not_found}

      token ->
        token |> Ecto.Changeset.change(revoked_at: DateTime.utc_now(:second)) |> Repo.update()
    end
  end

  @doc """
  Verifies a bearer token. Returns `{:ok, %Scope{}}` with the token attached, or `:error`.
  """
  def verify_api_token(plaintext) when is_binary(plaintext) do
    now = DateTime.utc_now(:second)

    query =
      from t in ApiToken,
        join: u in assoc(t, :user),
        where: t.token_hash == ^ApiToken.hash(plaintext) and is_nil(t.revoked_at),
        where: is_nil(t.expires_at) or t.expires_at > ^now,
        select: {t, u}

    case Repo.one(query) do
      {token, user} ->
        # Avoid a write on every request: only touch last_used_at once a minute.
        if is_nil(token.last_used_at) or DateTime.diff(now, token.last_used_at) > 60 do
          from(t in ApiToken, where: t.id == ^token.id)
          |> Repo.update_all(set: [last_used_at: now])
        end

        {:ok, %Scope{user: user, api_token: token, scopes: ApiToken.scope_list(token)}}

      nil ->
        :error
    end
  end

  def verify_api_token(_), do: :error

  ## Settings

  @doc """
  Checks whether the user is in sudo mode.

  The user is in sudo mode when the last authentication was done no further
  than 20 minutes ago. The limit can be given as second argument in minutes.
  """
  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_user, _minutes), do: false

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user email.

  See `Aperture.Accounts.User.email_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_email(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_email(user, attrs \\ %{}, opts \\ []) do
    User.email_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user email using the given token.

  If the token matches, the user email is updated and the token is deleted.
  """
  def update_user_email(user, token) do
    context = "change:#{user.email}"

    Repo.transact(fn ->
      with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
           %UserToken{sent_to: email} <- Repo.one(query),
           {:ok, user} <- Repo.update(User.email_changeset(user, %{email: email})),
           {_count, _result} <-
             Repo.delete_all(from(UserToken, where: [user_id: ^user.id, context: ^context])) do
        {:ok, user}
      else
        _ -> {:error, :transaction_aborted}
      end
    end)
  end

  @doc """
  Changes the email immediately. Only call this after re-authentication (sudo
  mode); private deployments have no outbound mail for confirmation links.
  """
  def update_user_email_now(%User{} = user, attrs) do
    user |> User.email_changeset(attrs) |> Repo.update()
  end

  @doc "Permanently deletes an account and its media files."
  def delete_user(%User{} = user) do
    media = Repo.all(from a in Aperture.Media.Asset, where: a.user_id == ^user.id)

    with {:ok, user} <- Repo.delete(user) do
      Enum.each(media, &Aperture.Media.delete_files/1)
      if user.avatar_path, do: File.rm(Path.join(Aperture.Media.root(), user.avatar_path))
      {:ok, user}
    end
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user password.

  See `Aperture.Accounts.User.password_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_password(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user password.

  Returns a tuple with the updated user, as well as a list of expired tokens.

  ## Examples

      iex> update_user_password(user, %{password: ...})
      {:ok, {%User{}, [...]}}

      iex> update_user_password(user, %{password: "too short"})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> update_user_and_delete_all_tokens()
  end

  ## Session

  @doc """
  Generates a session token.
  """
  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc """
  Gets the user with the given signed token.

  If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc """
  Gets the user with the given magic link token.
  """
  def get_user_by_magic_link_token(token) do
    with {:ok, query} <- UserToken.verify_magic_link_token_query(token),
         {user, _token} <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Logs the user in by magic link.

  There are three cases to consider:

  1. The user has already confirmed their email. They are logged in
     and the magic link is expired.

  2. The user has not confirmed their email and no password is set.
     In this case, the user gets confirmed, logged in, and all tokens -
     including session ones - are expired. In theory, no other tokens
     exist but we delete all of them for best security practices.

  3. The user has not confirmed their email but a password is set.
     This cannot happen in the default implementation but may be the
     source of security pitfalls. See the "Mixing magic link and password registration" section of
     `mix help phx.gen.auth`.
  """
  def login_user_by_magic_link(token) do
    {:ok, query} = UserToken.verify_magic_link_token_query(token)

    case Repo.one(query) do
      # Prevent session fixation attacks by disallowing magic links for unconfirmed users with password
      {%User{confirmed_at: nil, hashed_password: hash}, _token} when not is_nil(hash) ->
        raise """
        magic link log in is not allowed for unconfirmed users with a password set!

        This cannot happen with the default implementation, which indicates that you
        might have adapted the code to a different use case. Please make sure to read the
        "Mixing magic link and password registration" section of `mix help phx.gen.auth`.
        """

      {%User{confirmed_at: nil} = user, _token} ->
        user
        |> User.confirm_changeset()
        |> update_user_and_delete_all_tokens()

      {user, token} ->
        Repo.delete!(token)
        {:ok, {user, []}}

      nil ->
        {:error, :not_found}
    end
  end

  @doc ~S"""
  Delivers the update email instructions to the given user.

  ## Examples

      iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/users/settings/confirm-email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")

    Repo.insert!(user_token)
    UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))
  end

  @doc """
  Delivers the magic link login instructions to the given user.
  """
  def deliver_login_instructions(%User{} = user, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "login")
    Repo.insert!(user_token)
    UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token))
  end

  @doc """
  Deletes the signed token with the given context.
  """
  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## Token helper

  defp update_user_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(UserToken, user_id: user.id)

        Repo.delete_all(from(t in UserToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id)))

        {:ok, {user, tokens_to_expire}}
      end
    end)
  end
end
