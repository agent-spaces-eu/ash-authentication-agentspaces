defmodule AshAuthentication.AgentSpaces.IdentityTest do
  use ExUnit.Case, async: true

  alias AshAuthentication.AgentSpaces.Identity

  doctest Identity

  defp header(fields), do: fields |> Jason.encode!() |> Base.url_encode64(padding: false)

  test "decodes every field of version 1" do
    value =
      header(%{
        v: 1,
        portal: "013190e5",
        sub: "01a1c587",
        kind: "oauth",
        sid: "s1",
        scope: "mcp api",
        email: "ada@example.com",
        name: "Ada Lovelace",
        client_id: "client-1",
        exp: 1_794_315_653,
        locale: "nl"
      })

    assert {:ok,
            %Identity{
              v: 1,
              portal: "013190e5",
              sub: "01a1c587",
              kind: :oauth,
              sid: "s1",
              scope: ["mcp", "api"],
              email: "ada@example.com",
              name: "Ada Lovelace",
              client_id: "client-1",
              exp: 1_794_315_653,
              locale: "nl"
            }} = Identity.decode(value)
  end

  test "absent and empty fields are nil, and no scope is an empty list" do
    assert {:ok, %Identity{email: nil, name: nil, scope: [], exp: nil}} =
             Identity.decode(header(%{v: 1, sub: "u1", kind: "session", name: ""}))
  end

  test "takes the value with padding too" do
    value = %{v: 1, sub: "u", kind: "session"} |> Jason.encode!() |> Base.url_encode64()
    assert String.ends_with?(value, "=")
    assert {:ok, %Identity{sub: "u"}} = Identity.decode(value)
  end

  test "refuses another version" do
    assert {:error, {:unknown_version, 2}} =
             Identity.decode(header(%{v: 2, sub: "u1", kind: "session"}))

    assert {:error, :malformed} = Identity.decode(header(%{sub: "u1", kind: "session"}))
  end

  test "refuses a kind version 1 doesn't have" do
    assert {:error, {:unknown_kind, "robot"}} =
             Identity.decode(header(%{v: 1, sub: "u1", kind: "robot"}))
  end

  test "refuses what isn't an identity" do
    for value <- [
          "not base64!",
          Base.url_encode64("not json", padding: false),
          header([1, 2]),
          header(%{v: 1, kind: "session"}),
          header(%{v: 1, sub: "", kind: "session"}),
          header(%{v: 1, sub: 7, kind: "session"}),
          header(%{v: 1, sub: "u1", kind: "session", exp: "soon"}),
          header(%{v: 1, sub: "u1", kind: "session", scope: ["mcp"]}),
          header(%{v: 1, sub: "u1", kind: "session", email: %{}})
        ] do
      assert {:error, :malformed} = Identity.decode(value), value
    end

    assert {:error, :missing} = Identity.decode(nil)
    assert {:error, :missing} = Identity.decode("")
  end

  test "reads the header from a conn, a list or a map of headers" do
    value = Identity.encode(sub: "u1", kind: :session)

    conn = Plug.Test.conn(:get, "/") |> Plug.Conn.put_req_header("x-agentspaces-identity", value)
    assert {:ok, %Identity{sub: "u1"}} = Identity.from_headers(conn)

    assert {:ok, %Identity{sub: "u1"}} =
             Identity.from_headers([{"X-AgentSpaces-Identity", value}])

    assert {:ok, %Identity{sub: "u1"}} =
             Identity.from_headers(%{"x-agentspaces-identity" => value})

    assert {:error, :missing} = Identity.from_headers(Plug.Test.conn(:get, "/"))
    assert {:error, :missing} = Identity.from_headers([{"x-other", "1"}])
  end

  test "more than one header did not come from the edge alone" do
    value = Identity.encode(sub: "u1", kind: :session)

    assert {:error, :malformed} =
             Identity.from_headers([
               {"x-agentspaces-identity", value},
               {"x-agentspaces-identity", value}
             ])
  end

  test "encode and decode are each other's inverse" do
    identity = %Identity{sub: "u1", kind: :developer, scope: ["read_only"], email: "a@b.c"}
    assert {:ok, ^identity} = identity |> Identity.encode() |> Identity.decode()
  end
end
