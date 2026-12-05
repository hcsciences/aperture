defmodule Aperture.Accounts.Scope do
  @moduledoc """
  Defines the scope of the caller to be used throughout the app.

  The `Aperture.Accounts.Scope` allows public interfaces to receive
  information about the caller, such as if the call is initiated from an
  end-user, and if so, which user. Additionally, such a scope can carry fields
  such as "super user" or other privileges for use in authorization checks,
  or to ensure specific code paths can only be accessed for a given scope.

  It is useful for logging as well as for scoping pubsub subscriptions and
  broadcasts when a caller subscribes to an interface or performs a particular
  action.

  Feel free to extend the fields on this struct to fit the needs of
  growing application requirements.
  """

  alias Aperture.Accounts.User

  # A browser session or a signed-in app (`device`) may do anything its user
  # can. An API token is limited to its scopes.
  defstruct user: nil, api_token: nil, device: nil, scopes: :all

  @doc """
  Creates a scope for the given user.

  Returns nil if no user is given.
  """
  def for_user(%User{} = user) do
    %__MODULE__{user: user}
  end

  def for_user(nil), do: nil

  @doc "Whether the caller may perform an action that requires `scope`, such as \"content:read\"."
  def allows?(%__MODULE__{scopes: :all}, _scope), do: true
  def allows?(%__MODULE__{scopes: scopes}, scope) when is_list(scopes), do: scope in scopes
  def allows?(_, _), do: false

  def user_id(%__MODULE__{user: %User{id: id}}), do: id
  def user_id(_), do: nil
end
