defmodule AshAuthentication.AgentSpaces.TestTest do
  use ExUnit.Case, async: true

  import AshAuthentication.AgentSpaces.Test

  alias AshAuthentication.AgentSpaces.Identity

  test "an identity has the edge's defaults" do
    now = System.os_time(:second)

    assert %Identity{sub: "u1", kind: :session, portal: "test-portal", scope: [], exp: exp} =
             identity(sub: "u1")

    assert exp in (now + 299)..(now + 301)
  end

  test "takes every field, and a scope as a string" do
    assert %Identity{kind: :oauth, scope: ["mcp", "api"], client_id: "c", exp: 1} =
             identity(%{sub: "u1", kind: :oauth, scope: "mcp api", client_id: "c", exp: 1})
  end

  test "needs a sub" do
    assert_raise ArgumentError, ~r/needs a :sub/, fn -> identity(email: "a@b.c") end
    assert_raise ArgumentError, fn -> identity(sub: "") end
  end

  test "put_identity puts the header the plug reads, replacing any" do
    conn =
      Plug.Test.conn(:get, "/")
      |> put_identity(sub: "first")
      |> put_identity(sub: "u1", email: "ada@example.com")

    assert {:ok, %Identity{sub: "u1", email: "ada@example.com"}} = Identity.from_headers(conn)

    identity = identity(sub: "u2")
    assert identity_header(identity) == Identity.encode(identity)
    assert {:ok, ^identity} = identity |> identity_header() |> Identity.decode()
  end
end
