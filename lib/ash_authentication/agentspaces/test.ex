defmodule AshAuthentication.AgentSpaces.Test do
  @moduledoc """
  Helpers for an app's tests: requests as the portal's edge would pass them on.

  ```elixir
  import AshAuthentication.AgentSpaces.Test

  test "the dashboard greets the user", %{conn: conn} do
    conn =
      conn
      |> put_identity(sub: "user-1", email: "ada@example.com", name: "Ada")
      |> get(~p"/")

    assert html_response(conn, 200) =~ "Ada"
  end

  test "the MCP endpoint takes OAuth clients with the mcp scope", %{conn: conn} do
    conn = put_identity(conn, sub: "user-1", kind: :oauth, scope: ["mcp"])
    # ...
  end
  ```
  """

  alias AshAuthentication.AgentSpaces.Identity

  @doc """
  An identity as the edge would pass it on: `:sub` is required, `:kind` defaults to
  `:session`, `:portal` to `"test-portal"` and `:exp` to five minutes from now. Any other
  field of `AshAuthentication.AgentSpaces.Identity` may be given; `:scope` as a list or a
  space-separated string.
  """
  @spec identity(keyword | map) :: Identity.t()
  def identity(fields) do
    fields = Map.new(fields)

    unless is_binary(fields[:sub]) and fields[:sub] != "" do
      raise ArgumentError, "an identity needs a :sub"
    end

    scope =
      case Map.get(fields, :scope, []) do
        scope when is_binary(scope) -> String.split(scope, " ", trim: true)
        scope -> scope
      end

    struct!(
      Identity,
      fields
      |> Map.put_new(:kind, :session)
      |> Map.put_new(:portal, "test-portal")
      |> Map.put_new_lazy(:exp, fn -> System.os_time(:second) + 300 end)
      |> Map.put(:scope, scope)
      |> Map.delete(:v)
    )
  end

  @doc "The `x-agentspaces-identity` header's value for an identity's fields (see `identity/1`)."
  @spec identity_header(keyword | map | Identity.t()) :: String.t()
  def identity_header(%Identity{} = identity), do: Identity.encode(identity)
  def identity_header(fields), do: fields |> identity() |> Identity.encode()

  @doc """
  Puts the identity header on a test conn (`Phoenix.ConnTest`, `Plug.Test`), replacing
  any.
  """
  @spec put_identity(Plug.Conn.t(), keyword | map | Identity.t()) :: Plug.Conn.t()
  def put_identity(conn, fields) do
    Plug.Conn.put_req_header(conn, Identity.header(), identity_header(fields))
  end
end
