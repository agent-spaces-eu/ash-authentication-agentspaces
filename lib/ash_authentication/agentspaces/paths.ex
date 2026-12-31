defmodule AshAuthentication.AgentSpaces.Paths do
  @moduledoc """
  The portal's own paths, which the edge answers on the app's address
  ([Sessions, sign-out and API clients](https://docs.agent-spaces.eu/building-blocks/web-portals/sessions/)).
  Requests for them never reach the app: link to them.
  """

  @doc """
  Sign-in: refreshes an expired session silently, or shows the sign-in page, and comes
  back to `return_to` (a path on the app's address; `/` without one).

      iex> AshAuthentication.AgentSpaces.Paths.sign_in("/orders?page=2")
      "/_portal/start?return_to=/orders%3Fpage%3D2"
  """
  @spec sign_in(String.t() | nil) :: String.t()
  def sign_in(return_to \\ nil)
  def sign_in(nil), do: "/_portal/start"

  def sign_in(return_to) when is_binary(return_to),
    do:
      "/_portal/start?return_to=" <>
        URI.encode(return_to, &(URI.char_unreserved?(&1) or &1 == ?/))

  @doc """
  Sign-out: a `GET` asks for confirmation, a `POST` (with `return_to`) signs out at once;
  `AshAuthentication.AgentSpaces.Components.sign_out/1` is that form.
  """
  @spec sign_out() :: String.t()
  def sign_out, do: "/_portal/sign-out"

  @doc "The user's account page: password, two-factor, sign out everywhere."
  @spec account() :: String.t()
  def account, do: "/_portal/account"

  @doc """
  Refresh: `POST` it (same origin, no body) when a `fetch` of the app's own API answers
  `401`, then retry once: `204` means refreshed, `401` that the session is gone.
  """
  @spec refresh() :: String.t()
  def refresh, do: "/_portal/refresh"
end
