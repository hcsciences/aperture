defmodule Aperture.Accounts do
  @moduledoc """
  The Accounts context.
  """

  import Ecto.Query, warn: false
  alias Aperture.Repo

  alias Aperture.Accounts.{User, UserToken, UserNotifier, ApiToken, Scope, Invite, Passkey}
  alias Aperture.{Audit, Server}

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
    if User.valid_password?(user, password) and not User.suspended?(user), do: user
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

    if User.valid_password?(user, password) and not User.suspended?(user), do: user
  end

  @doc "Gets a user by username or email, without checking a password."
  def get_user_by_login(login) when is_binary(login) do
    login = login |> String.trim() |> String.trim_leading("@")

    cond do
      login == "" -> nil
      String.contains?(login, "@") -> Repo.get_by(User, email: login)
      true -> Repo.get_by(User, username: login)
    end
  end

  def get_user_by_login(_), do: nil

  @doc "Gets an active user by username (case-insensitive). Suspended accounts read as missing."
  def get_user_by_username(username) when is_binary(username) do
    Repo.one(
      from u in User,
        where: u.username == ^String.trim_leading(username, "@") and is_nil(u.suspended_at)
    )
  end

  def get_user_by_username!(username) do
    Repo.get_by!(User, username: String.trim_leading(username, "@"))
  end

  def get_user(id), do: Repo.get(User, id)

  @doc "Fetches users by usernames, ignoring unknown names."
  def list_users_by_usernames(usernames) when is_list(usernames) do
    names = usernames |> Enum.map(&String.trim_leading(&1, "@")) |> Enum.uniq()

    if names == [],
      do: [],
      else: Repo.all(from u in User, where: u.username in ^names and is_nil(u.suspended_at))
  end

  @doc "Searches users by username or display name."
  def search_users(query, limit \\ 20) do
    q = query |> String.trim() |> String.trim_leading("@")

    if q == "" do
      []
    else
      from(u in User,
        where: is_nil(u.suspended_at),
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
      where: u.id != ^id and u.id not in subquery(following) and is_nil(u.suspended_at),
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
  def register_user(attrs, opts \\ []) do
    # There is no outbound mail on a private tailnet deployment, so accounts are
    # confirmed at registration; the password is the credential.
    %User{confirmed_at: DateTime.utc_now(:second), role: opts[:role] || "member"}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Signs up a new account through the public sign-up page, enforcing the
  server's rules:

    * a server with no accounts needs the setup code, and that first account
      becomes the admin;
    * `"invite"` mode needs a usable invite link;
    * `"closed"` mode refuses everyone;
    * `"open"` mode lets anyone in.

  Options: `:invite` (the invite link token) and `:setup_code`.
  Returns `{:ok, user}`, `{:error, changeset}` or `{:error, reason}` where
  reason is `:setup_code_required`, `:invite_required` or `:signup_closed`.
  """
  def sign_up(attrs, opts \\ []) do
    Repo.transact(fn ->
      with {:ok, role, invite} <- signup_gate(opts),
           {:ok, user} <- register_user(attrs, role: role) do
        if invite do
          invite
          |> Ecto.Changeset.change(used_at: DateTime.utc_now(:second), used_by_id: user.id)
          |> Repo.update!()
        end

        Audit.security(user, "account_created",
          metadata: %{via: if(invite, do: "invite", else: role)}
        )

        {:ok, user}
      end
    end)
  end

  defp signup_gate(opts) do
    cond do
      Server.needs_setup?() ->
        if Server.valid_setup_code?(opts[:setup_code]),
          do: {:ok, "admin", nil},
          else: {:error, :setup_code_required}

      Server.signup_mode() == "closed" ->
        {:error, :signup_closed}

      invite = opts[:invite] && get_usable_invite(opts[:invite]) ->
        {:ok, "member", invite}

      Server.signup_mode() == "open" ->
        {:ok, "member", nil}

      true ->
        {:error, :invite_required}
    end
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
    now = DateTime.utc_now(:second)

    from(t in ApiToken,
      where: t.user_id == ^user_id and is_nil(t.revoked_at) and t.expires_at > ^now,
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
        where: is_nil(u.suspended_at),
        where: not is_nil(t.expires_at) and t.expires_at > ^now,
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

  @doc """
  Verifies any bearer token: an agent token (`apt_…`) or a signed-in app's
  access token (`apa_…`).
  """
  def verify_bearer("apa_" <> _ = token), do: Aperture.Devices.verify_access_token(token)
  def verify_bearer(token), do: verify_api_token(token)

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
  def generate_user_session_token(user, info \\ []) do
    {token, user_token} = UserToken.build_session_token(user, info)
    Repo.insert!(user_token)
    token
  end

  @doc "Records that a session was just used (at most once a minute)."
  def touch_session(token, ip) when is_binary(token) do
    hash = UserToken.hash(token)

    # Pages load many images, each an authenticated request: only write once a
    # minute per session.
    if Aperture.RateLimit.hit({:touch_session, hash}, 1, :timer.minutes(1)) == :ok do
      from(t in UserToken, where: t.token == ^hash and t.context == "session")
      |> Repo.update_all(set: [last_seen_at: DateTime.utc_now(:second), ip: ip])
    end

    :ok
  end

  @doc "The user's signed-in browser sessions, most recently used first."
  def list_user_sessions(%User{id: uid}) do
    from(t in UserToken,
      where: t.user_id == ^uid and t.context == "session",
      where: t.inserted_at > ago(14, "day"),
      order_by: [desc: t.last_seen_at, desc: t.inserted_at]
    )
    |> Repo.all()
  end

  @doc "Whether `session` is the one identified by the raw `token`."
  def current_session?(%UserToken{token: stored}, token) when is_binary(token),
    do: Plug.Crypto.secure_compare(stored, UserToken.hash(token))

  def current_session?(_, _), do: false

  @doc "Signs out one of the user's sessions. Returns the deleted token row."
  def delete_user_session(%User{id: uid}, session_id) do
    case Repo.get_by(UserToken, id: session_id, user_id: uid, context: "session") do
      nil -> {:error, :not_found}
      t -> Repo.delete(t)
    end
  end

  @doc """
  Gets the user with the given signed token.

  If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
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
  Deletes the signed token with the given context.
  """
  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^UserToken.hash(token), context: "session"]))
    :ok
  end

  ## Token helper

  defp update_user_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(UserToken, user_id: user.id)

        Repo.delete_all(from(t in UserToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id)))

        # Signed-in apps go too: "signs you out everywhere" includes phones.
        Aperture.Devices.revoke_all(user)

        {:ok, {user, tokens_to_expire}}
      end
    end)
  end

  ## Invites

  @invite_lifetimes [1, 7, 30]

  def invite_lifetimes, do: @invite_lifetimes

  @doc "Creates an invite link. Returns `{:ok, invite}` with `invite.plaintext` set once."
  def create_invite(user, attrs \\ %{}) do
    case current_admin(user) do
      %User{} = admin -> do_create_invite(admin, attrs)
      nil -> {:error, :forbidden}
    end
  end

  defp do_create_invite(admin, attrs) do
    days =
      case attrs["expires_in_days"] || attrs[:expires_in_days] || 7 do
        d when is_binary(d) -> String.to_integer(d)
        d -> d
      end

    days = if days in @invite_lifetimes, do: days, else: 7
    token = :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)
    note = (attrs["note"] || attrs[:note] || "") |> String.trim() |> String.slice(0, 80)

    %Invite{
      token_hash: Invite.hash(token),
      created_by_id: admin.id,
      note: if(note == "", do: nil, else: note),
      expires_at: DateTime.utc_now(:second) |> DateTime.add(days, :day)
    }
    |> Repo.insert()
    |> case do
      {:ok, invite} ->
        Audit.security(admin, "invite_created", target_type: "invite", target_id: invite.id)
        {:ok, %{invite | plaintext: token}}

      error ->
        error
    end
  end

  @doc "Invites that are still open, newest first."
  def list_open_invites do
    now = DateTime.utc_now(:second)

    from(i in Invite,
      where: is_nil(i.used_at) and is_nil(i.revoked_at) and i.expires_at > ^now,
      order_by: [desc: i.inserted_at],
      preload: [:created_by]
    )
    |> Repo.all()
  end

  def revoke_invite(user, id) do
    case current_admin(user) do
      %User{} = admin -> do_revoke_invite(admin, id)
      nil -> {:error, :forbidden}
    end
  end

  defp do_revoke_invite(admin, id) do
    case Repo.get(Invite, id) do
      nil ->
        {:error, :not_found}

      invite ->
        Audit.security(admin, "invite_revoked", target_type: "invite", target_id: invite.id)
        invite |> Ecto.Changeset.change(revoked_at: DateTime.utc_now(:second)) |> Repo.update()
    end
  end

  @doc "The invite for a link token, if it can still be used."
  def get_usable_invite(token) when is_binary(token) and token != "" do
    case Repo.get_by(Invite, token_hash: Invite.hash(token)) do
      %Invite{} = invite -> if Invite.usable?(invite), do: invite
      nil -> nil
    end
  end

  def get_usable_invite(_), do: nil

  @doc "Revokes every agent token the user has. Returns how many."
  def revoke_all_api_tokens(%User{id: uid}) do
    {n, _} =
      from(t in ApiToken, where: t.user_id == ^uid and is_nil(t.revoked_at))
      |> Repo.update_all(set: [revoked_at: DateTime.utc_now(:second)])

    n
  end

  ## Administration

  @doc """
  The acting user, re-read from the database, if they are an admin right now.
  Every admin action goes through this, so a role taken away takes effect
  immediately, even in a page that was opened before.
  """
  def current_admin(%User{id: id}) do
    case Repo.get(User, id) do
      %User{role: "admin"} = admin -> admin
      _ -> nil
    end
  end

  def current_admin(_), do: nil

  def list_users_for_admin do
    from(u in User, order_by: [asc: u.inserted_at]) |> Repo.all()
  end

  def admin_count, do: Repo.aggregate(from(u in User, where: u.role == "admin"), :count)

  @doc "Changes a member's role. The last admin can't step down."
  def set_role(actor, %User{} = user, role) when role in ~w(admin member) do
    case current_admin(actor) do
      %User{} = admin -> do_set_role(admin, Repo.get!(User, user.id), role)
      nil -> {:error, :forbidden}
    end
  end

  def set_role(_, _, _), do: {:error, :forbidden}

  defp do_set_role(admin, user, role) do
    if user.role == "admin" and role == "member" and admin_count() <= 1 do
      {:error, :last_admin}
    else
      with {:ok, user} <- user |> Ecto.Changeset.change(role: role) |> Repo.update() do
        Audit.security(admin, "role_changed",
          target_type: "user",
          target_id: user.id,
          metadata: %{role: role}
        )

        Audit.security(user, "role_changed_by_admin", metadata: %{role: role, by: admin.id})
        {:ok, user}
      end
    end
  end

  @doc """
  Suspends an account: it can't sign in, every session, device and agent token
  it has is ended, and its profile, posts, stories and comments are hidden from
  everyone else. Admins can't be suspended (remove admin first).
  """
  def suspend_user(actor, %User{} = user) do
    with %User{} = admin <- current_admin(actor) || {:error, :forbidden},
         %User{role: "member", suspended_at: nil} = user <-
           Repo.get!(User, user.id) || {:error, :forbidden} do
      now = DateTime.utc_now(:second)

      sessions = list_user_sessions(user)

      {:ok, user} =
        Repo.transact(fn ->
          Repo.delete_all(from t in UserToken, where: t.user_id == ^user.id)
          revoke_all_api_tokens(user)
          Aperture.Devices.revoke_all(user)
          user |> Ecto.Changeset.change(suspended_at: now) |> Repo.update()
        end)

      # Open pages drop at once rather than at their next request.
      ApertureWeb.UserAuth.disconnect_sessions(sessions)

      Audit.security(admin, "account_suspended", target_type: "user", target_id: user.id)
      Audit.security(user, "suspended_by_admin", metadata: %{by: admin.id})
      {:ok, user}
    else
      %User{} -> {:error, :forbidden}
      error -> error
    end
  end

  @doc "Lifts a suspension. The person signs in again as usual."
  def unsuspend_user(actor, %User{} = user) do
    case current_admin(actor) do
      %User{} = admin ->
        {:ok, user} =
          Repo.get!(User, user.id) |> Ecto.Changeset.change(suspended_at: nil) |> Repo.update()

        Audit.security(admin, "account_unsuspended", target_type: "user", target_id: user.id)
        {:ok, user}

      nil ->
        {:error, :forbidden}
    end
  end

  @doc """
  Creates a single-use password reset link for `user`, valid for 24 hours. The
  admin hands it over in person or over a trusted channel. Returns the token.
  """
  def create_password_reset(actor, %User{} = user) do
    case current_admin(actor) do
      %User{} = admin -> do_create_password_reset(admin, user)
      nil -> {:error, :forbidden}
    end
  end

  defp do_create_password_reset(admin, user) do
    from(t in UserToken, where: t.user_id == ^user.id and t.context == "reset_password")
    |> Repo.delete_all()

    {token, row} = UserToken.build_reset_password_token(user)
    Repo.insert!(row)
    Audit.security(admin, "password_reset_created", target_type: "user", target_id: user.id)
    Audit.security(user, "password_reset_created_by_admin", metadata: %{by: admin.id})
    {:ok, token}
  end

  def get_user_by_reset_password_token(token) do
    with {:ok, query} <- UserToken.verify_reset_password_token_query(token),
         %User{} = user <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Sets a new password from a reset link. Signs the account out everywhere and
  uses up the link.
  """
  def reset_user_password(%User{} = user, attrs) do
    with {:ok, {user, expired}} <-
           user |> User.password_changeset(attrs) |> update_user_and_delete_all_tokens() do
      # A reset means someone may have had access: their agent tokens go too.
      revoke_all_api_tokens(user)
      Audit.security(user, "password_reset")
      {:ok, {user, expired}}
    end
  end

  @doc "Turns off two-factor for someone who lost their devices and recovery codes."
  def admin_reset_two_factor(actor, %User{} = user) do
    case current_admin(actor) do
      %User{} = admin -> do_admin_reset_two_factor(admin, user)
      nil -> {:error, :forbidden}
    end
  end

  defp do_admin_reset_two_factor(admin, user) do
    Repo.transact(fn ->
      from(p in Passkey, where: p.user_id == ^user.id) |> Repo.delete_all()
      from(c in Aperture.Accounts.RecoveryCode, where: c.user_id == ^user.id) |> Repo.delete_all()

      {:ok, user} =
        user |> Ecto.Changeset.change(totp_secret: nil, totp_enabled_at: nil) |> Repo.update()

      # Whoever is locked out may not be the only one who had access.
      revoke_all_api_tokens(user)
      Aperture.Devices.revoke_all(user)

      Audit.security(admin, "two_factor_reset", target_type: "user", target_id: user.id)
      Audit.security(user, "two_factor_reset_by_admin", metadata: %{by: admin.id})
      {:ok, user}
    end)
  end

  def has_passkeys?(%User{id: id}),
    do: Repo.exists?(from(p in Passkey, where: p.user_id == ^id))
end
