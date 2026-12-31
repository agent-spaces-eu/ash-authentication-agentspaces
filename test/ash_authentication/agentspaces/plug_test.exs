defmodule AshAuthentication.AgentSpaces.PlugTest do
  use AshAuthentication.AgentSpaces.DataCase, async: true

  import ExUnit.CaptureLog
  import Plug.Test

  alias AshAuthentication.AgentSpaces.Plug, as: IdentityPlug

  defp call(conn, opts) do
    opts = Keyword.put_new(opts, :resource, TestUser)
    IdentityPlug.call(conn, IdentityPlug.init(opts))
  end

  defp request(path \\ "/"), do: conn(:get, path)

  test "a signed-in request gets current_user and the Ash actor" do
    conn = request() |> put_identity(sub: "u1", email: "ada@example.com") |> call([])

    refute conn.halted
    assert %TestUser{portal_sub: "u1"} = user = conn.assigns.current_user
    assert Ash.PlugHelpers.get_actor(conn) == user
    assert %Identity{sub: "u1", kind: :session} = conn.assigns.agentspaces_identity
  end

  test "takes oauth and developer requests by default" do
    for kind <- [:oauth, :developer] do
      conn = request() |> put_identity(sub: "u-#{kind}", kind: kind) |> call([])
      refute conn.halted, "#{kind} was refused"
    end
  end

  test "the sign-in action gets the conn's tenant and context" do
    conn =
      request()
      |> Ash.PlugHelpers.set_context(%{shared: %{from: :plug}})
      |> put_identity(sub: "u1")
      |> call([])

    refute conn.halted
  end

  test "a browser without the header goes to the portal's sign-in, and comes back" do
    conn = request("/bookings/7?tab=all&q=a b") |> call([])

    assert conn.halted
    assert conn.status == 302

    assert Plug.Conn.get_resp_header(conn, "location") == [
             "/_portal/start?return_to=/bookings/7%3Ftab%3Dall%26q%3Da%20b"
           ]
  end

  test "an API pipeline answers 401" do
    conn = request() |> call(on_missing: :unauthorized)
    assert {conn.halted, conn.status} == {true, 401}
  end

  test "a header of another version is refused like none, and logged once" do
    value =
      %{v: 2, sub: "u1", kind: "session"} |> Jason.encode!() |> Base.url_encode64(padding: false)

    :persistent_term.erase({IdentityPlug, :logged, :unknown_version})

    log =
      capture_log(fn ->
        for _ <- 1..2 do
          conn =
            request() |> Plug.Conn.put_req_header("x-agentspaces-identity", value) |> call([])

          assert conn.status == 302
        end
      end)

    assert [_] = Regex.scan(~r/refused the identity header/, log)
    assert log =~ "{:unknown_version, 2}"
  end

  test "a service request is refused: only the sign-up approval call makes it" do
    conn = request() |> put_identity(sub: "auth", kind: :service) |> call([])
    assert {conn.halted, conn.status} == {true, 403}
    assert [] = Ash.read!(TestUser)
  end

  test "kinds: restricts a pipeline" do
    conn = request() |> put_identity(sub: "u1") |> call(kinds: [:oauth])
    assert {conn.halted, conn.status} == {true, 403}

    conn =
      request() |> put_identity(sub: "u1", kind: :oauth, scope: ["mcp"]) |> call(kinds: [:oauth])

    refute conn.halted
  end

  test "a pipeline can never take service, nor a kind that doesn't exist" do
    assert_raise ArgumentError, ~r/never takes kind :service/, fn ->
      IdentityPlug.init(resource: TestUser, kinds: [:session, :service])
    end

    assert_raise ArgumentError, ~r/unknown kinds/, fn ->
      IdentityPlug.init(resource: TestUser, kinds: [:robot])
    end

    assert_raise ArgumentError, ~r/on_missing/, fn ->
      IdentityPlug.init(resource: TestUser, on_missing: :nothing)
    end
  end

  test "a person the app has no user for is refused" do
    conn = request() |> put_identity(sub: "stranger") |> call(resource: ApprovedUser)
    assert {conn.halted, conn.status} == {true, 403}
  end

  test "a write the resource refuses is a refusal, not a failure" do
    conn = request() |> put_identity(sub: "u1", locale: "nl-BE") |> call(resource: LooseUser)
    assert {conn.halted, conn.status} == {true, 403}
  end

  describe "anonymous visitors" do
    test "pass without a user or actor" do
      conn = request() |> call(allow_anonymous?: true)

      refute conn.halted
      assert conn.assigns.current_user == nil
      assert conn.assigns.agentspaces_identity == nil
      assert Ash.PlugHelpers.get_actor(conn) == nil
    end

    test "and signed-in people still sign in" do
      conn = request() |> put_identity(sub: "u1") |> call(allow_anonymous?: true)
      assert %TestUser{portal_sub: "u1"} = conn.assigns.current_user
    end

    test "an unreadable header is a visitor too" do
      conn =
        request()
        |> Plug.Conn.put_req_header("x-agentspaces-identity", "garbage!")
        |> call(allow_anonymous?: true)

      refute conn.halted
      assert conn.assigns.current_user == nil
    end
  end

  test "assign: names the assign" do
    conn = request() |> put_identity(sub: "u1") |> call(assign: :me)
    assert %TestUser{} = conn.assigns.me
  end

  test "on_error: answers refusals the app's own way" do
    on_error = fn conn, reason ->
      conn
      |> Plug.Conn.assign(:reason, reason)
      |> Plug.Conn.send_resp(418, "")
      |> Plug.Conn.halt()
    end

    assert request() |> call(on_error: on_error) |> Map.get(:assigns) |> Map.get(:reason) ==
             :missing

    conn = request() |> put_identity(sub: "a", kind: :service) |> call(on_error: on_error)
    assert {conn.status, conn.assigns.reason} == {418, {:kind, :service}}

    conn = request() |> put_identity(sub: "x") |> call(resource: ApprovedUser, on_error: on_error)
    assert {:sign_in, %AshAuthentication.Errors.AuthenticationFailed{}} = conn.assigns.reason
  end

  test "names the strategy" do
    conn = request() |> put_identity(sub: "u1") |> call(resource: OpenUser, strategy: :portal)
    assert %OpenUser{sub: "u1"} = conn.assigns.current_open_user
  end

  test "a database that fails answers 503, so the browser tries again" do
    log =
      capture_log(fn ->
        conn = request() |> put_identity(sub: "u1") |> call(resource: UnreachableUser)
        assert {conn.halted, conn.status} == {true, 503}
      end)

    assert log =~ "sign-in failed"
  end

  describe "scopes" do
    test "an OAuth request must carry every scope the pipeline asks for" do
      conn =
        request("/mcp")
        |> put_identity(sub: "u1", kind: :oauth, scope: ["mcp", "api"])
        |> call(kinds: [:oauth, :session], scopes: ["mcp"])

      refute conn.halted

      conn =
        request("/mcp")
        |> put_identity(sub: "u1", kind: :oauth, scope: ["api"])
        |> call(kinds: [:oauth], scopes: ["mcp"])

      assert {conn.status, conn.resp_body} == {403, "this needs the scope mcp\n"}
    end

    test "other kinds are not checked for scopes" do
      conn =
        request("/mcp")
        |> put_identity(sub: "u1", kind: :session)
        |> call(kinds: [:oauth, :session], scopes: ["mcp"])

      refute conn.halted
    end

    test "on_error gets the missing scopes" do
      on_error = fn conn, reason ->
        send(self(), {:reason, reason})
        conn |> Plug.Conn.send_resp(418, "") |> Plug.Conn.halt()
      end

      request()
      |> put_identity(sub: "u1", kind: :oauth)
      |> call(kinds: [:oauth], scopes: ["mcp", "api"], on_error: on_error)

      assert_received {:reason, {:scope, ["mcp", "api"]}}
    end
  end
end
