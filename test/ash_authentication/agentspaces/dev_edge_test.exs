defmodule AshAuthentication.AgentSpaces.DevEdgeTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Plug.Test

  alias AshAuthentication.AgentSpaces
  alias AshAuthentication.AgentSpaces.{DevEdge, Identity}

  # An endpoint as AgentSpaces.exposed/1 sees it: a server, listening as configured.
  defmodule Exposed do
    @moduledoc false
    def config(:otp_app), do: :ash_authentication_agentspaces
    def config(:http), do: Application.get_env(:ash_authentication_agentspaces, __MODULE__)[:http]
    def config(:https), do: nil
  end

  setup do
    Application.put_env(:ash_authentication_agentspaces, DevEdge,
      identity: [sub: "dev-user", email: "dev@example.com"]
    )

    Application.put_env(:ash_authentication_agentspaces, Exposed,
      server: true,
      http: [ip: {127, 0, 0, 1}]
    )

    on_exit(fn ->
      Application.delete_env(:ash_authentication_agentspaces, DevEdge)
      Application.delete_env(:ash_authentication_agentspaces, Exposed)
    end)
  end

  defp listen(http),
    do: Application.put_env(:ash_authentication_agentspaces, Exposed, server: true, http: http)

  defp call(conn), do: DevEdge.call(conn, DevEdge.init([]))

  test "replaces any identity header with the configured one, without an exp" do
    conn =
      conn(:get, "/")
      |> Plug.Conn.put_req_header("x-agentspaces-identity", "forged")
      |> Plug.Conn.put_req_header("x-agentspaces-other", "forged")
      |> Plug.Conn.put_private(:phoenix_endpoint, Exposed)
      |> call()

    refute conn.halted
    assert Plug.Conn.get_req_header(conn, "x-agentspaces-other") == []

    assert {:ok, %Identity{sub: "dev-user", email: "dev@example.com", kind: :session, exp: nil}} =
             Identity.from_headers(conn)
  end

  test "identity: nil passes requests on as an anonymous visitor's" do
    Application.put_env(:ash_authentication_agentspaces, DevEdge, identity: nil)

    conn =
      conn(:get, "/") |> Plug.Conn.put_req_header("x-agentspaces-identity", "forged") |> call()

    assert Identity.from_headers(conn) == {:error, :missing}
    assert DevEdge.live_identity(Exposed) == nil
  end

  test "refuses requests from anywhere but loopback" do
    conn = %{conn(:get, "/") | remote_ip: {10, 0, 0, 7}} |> call()
    assert {conn.status, conn.halted} == {403, true}

    conn = %{conn(:get, "/") | remote_ip: {0, 0, 0, 0, 0, 0, 0, 1}} |> call()
    refute conn.halted
  end

  test "refuses to run when the endpoint listens beyond loopback" do
    listen(port: 4000)

    assert_raise RuntimeError, ~r/listens on \[http: :any\], not on loopback only/, fn ->
      conn(:get, "/") |> Plug.Conn.put_private(:phoenix_endpoint, Exposed) |> call()
    end

    assert_raise RuntimeError, ~r/not on loopback only/, fn -> DevEdge.live_identity(Exposed) end
  end

  test "refuses to run in a release" do
    System.put_env("RELEASE_NAME", "my_app")

    try do
      assert_raise RuntimeError, ~r/refuses to run in a release/, fn -> call(conn(:get, "/")) end
    after
      System.delete_env("RELEASE_NAME")
    end
  end

  test "is off unless configured" do
    Application.delete_env(:ash_authentication_agentspaces, DevEdge)
    assert DevEdge.live_identity(Exposed) == nil
  end

  describe "warn_unless_loopback/1" do
    test "is quiet for loopback listeners and endpoints without a server" do
      for ip <- [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}, :loopback, {:local, "/tmp/app.sock"}] do
        listen(ip: ip, port: 4000)

        assert capture_log(fn -> assert AgentSpaces.warn_unless_loopback(Exposed) == :ok end) ==
                 ""
      end

      Application.put_env(:ash_authentication_agentspaces, Exposed,
        server: false,
        http: [port: 4000]
      )

      assert AgentSpaces.warn_unless_loopback(Exposed) == :ok
      assert AgentSpaces.warn_unless_loopback(AgentSpaces.TestWeb.Endpoint) == :ok
    end

    test "warns for any other address" do
      listen(ip: {0, 0, 0, 0}, port: 4000)

      log =
        capture_log(fn ->
          assert AgentSpaces.warn_unless_loopback(Exposed) == {:exposed, [http: {0, 0, 0, 0}]}
        end)

      assert log =~ "listens on http {0, 0, 0, 0}"
      assert log =~ "Listen on 127.0.0.1 only"
    end
  end

  describe "LoopbackCheck" do
    test "warns once at boot, as a temporary child, and exits" do
      listen(ip: {0, 0, 0, 0}, port: 4000)

      log =
        capture_log(fn ->
          {:ok, pid} =
            Supervisor.start_link([{AgentSpaces.LoopbackCheck, Exposed}],
              strategy: :one_for_one
            )

          ref = Process.monitor(pid)
          Process.sleep(50)

          # Done and gone: a temporary child that exited is not restarted.
          assert Supervisor.which_children(pid) == []
          assert Process.alive?(pid)

          Supervisor.stop(pid)
          assert_receive {:DOWN, ^ref, :process, ^pid, _}
        end)

      assert log =~ "listens on http {0, 0, 0, 0}"
    end
  end
end
