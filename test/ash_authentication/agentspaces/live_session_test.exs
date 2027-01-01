defmodule AshAuthentication.AgentSpaces.LiveSessionTest do
  use AshAuthentication.AgentSpaces.DataCase, async: false

  # A refused connected mount logs its crash.
  @moduletag :capture_log

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias AshAuthentication.AgentSpaces.DevEdge

  @endpoint AshAuthentication.AgentSpaces.TestWeb.Endpoint

  # The upgrade's headers, apart from the page load's.
  defp upgrade_headers(conn, headers),
    do: Plug.Conn.put_private(conn, :live_view_connect_info, %{x_headers: headers})

  defp header(fields), do: [{"x-agentspaces-identity", identity_header(fields)}]

  test "the page load takes the plug's user, the socket signs in from its own upgrade" do
    conn = build_conn() |> put_identity(sub: "u1", email: "ada@example.com")

    assert html_response(get(conn, "/"), 200) =~ ~s(<p id="user">u1</p>)

    {:ok, view, html} = live(conn, "/")
    assert html =~ ~s(<p id="user">u1</p>)
    assert render(view) =~ ~s(<p id="kind">session</p>)
  end

  test "the socket's identity wins over the page load's" do
    conn =
      build_conn()
      |> put_identity(sub: "u1")
      |> upgrade_headers(header(sub: "u2"))

    {:ok, view, _html} = live(conn, "/")
    assert render(view) =~ ~s(<p id="user">u2</p>)
  end

  test "the page load applies the live session's kinds to the plug's user" do
    conn = build_conn() |> put_identity(sub: "u1", kind: :oauth, scope: ["mcp"])
    assert_error_sent(403, fn -> get(conn, "/open") end)

    conn = build_conn() |> put_identity(sub: "u1")
    assert html_response(get(conn, "/open"), 200) =~ ~s(<p id="user">u1</p>)
  end

  test "the page load refuses the plug's anonymous visitor, unless the live session allows one" do
    assert redirected_to(get(build_conn(), "/open"), 302) == "/_portal/start"
    assert html_response(get(build_conn(), "/open/anonymous"), 200) =~ "anonymous"
  end

  test "without a pipeline plug the page load signs in from its own header" do
    conn = build_conn() |> put_identity(sub: "u1")
    assert html_response(get(conn, "/bare"), 200) =~ ~s(<p id="user">u1</p>)
  end

  test "an upgrade without the header goes to the portal's sign-in" do
    conn = build_conn() |> put_identity(sub: "u1") |> upgrade_headers([])
    assert {:error, {:redirect, %{to: "/_portal/start"}}} = live(conn, "/bare")
  end

  test "an upgrade with an unknown version goes to the portal's sign-in" do
    bad = Base.url_encode64(~s({"v":2,"sub":"u1","kind":"session"}), padding: false)

    conn =
      build_conn()
      |> put_identity(sub: "u1")
      |> upgrade_headers([{"x-agentspaces-identity", bad}])

    assert {:error, {:redirect, %{to: "/_portal/start"}}} = live(conn, "/bare")
  end

  test "a page load without the header goes to the portal's sign-in" do
    assert redirected_to(get(build_conn(), "/bare"), 302) == "/_portal/start"
  end

  test "anonymous visitors mount without a user, when allowed" do
    {:ok, view, _html} = live(build_conn(), "/bare/anonymous")
    assert render(view) =~ ~s(<p id="user">anonymous</p>)

    {:ok, view, _html} = build_conn() |> put_identity(sub: "u1") |> live("/bare/anonymous")
    assert render(view) =~ ~s(<p id="user">u1</p>)
  end

  test "a kind the live session doesn't take is refused with 403" do
    conn = build_conn() |> put_identity(sub: "u1")

    assert_error_sent(403, fn -> get(conn, "/bare/oauth") end)

    {:ok, view, _html} =
      build_conn() |> put_identity(sub: "u1", kind: :oauth, scope: ["mcp"]) |> live("/bare/oauth")

    assert render(view) =~ ~s(<p id="kind">oauth</p>)
  end

  test "a user who lost access between the page load and the upgrade gets no socket" do
    {:ok, _} =
      ApprovedUser
      |> Ash.Changeset.for_create(:create, %{portal_sub: "u1"})
      |> Ash.create(authorize?: false)

    conn = build_conn() |> put_identity(sub: "u1")
    assert html_response(get(conn, "/bare/approved"), 200) =~ ~s(<p id="user">u1</p>)

    conn = upgrade_headers(conn, header(sub: "someone-else"))

    # LiveView answers a refusal in the connected mount by reloading the page, which the
    # page load then refuses with the exception's status.
    assert %{reason: "reload", status: 403} =
             catch_refused(fn -> live(conn, "/bare/approved") end)

    assert_error_sent(403, fn ->
      get(upgrade_headers(build_conn(), []) |> put_identity(sub: "nobody"), "/bare/approved")
    end)
  end

  test "the socket ends at exp: it asks the page to reconnect, then reloads it" do
    exp = System.os_time(:second)

    {:ok, view, _html} =
      build_conn()
      |> put_identity(sub: "u1", exp: exp)
      |> live("/bare/short?tab=2")

    assert_push_event(view, "agentspaces:expired", %{refresh: "/_portal/refresh"})
    assert_redirect(view, "/_portal/start?return_to=/bare/short%3Ftab%3D2", 1_000)
  end

  test "past exp the socket takes no more events, also before the page reloads" do
    {:ok, view, _html} =
      build_conn() |> put_identity(sub: "u1", exp: nil) |> live("/bare/long-grace")

    assert render_click(view, "work") =~ ~s(<p id="work">1</p>)

    {:ok, view, _html} =
      build_conn()
      |> put_identity(sub: "u1", exp: System.os_time(:second))
      |> live("/bare/long-grace")

    assert_push_event(view, "agentspaces:expired", _)
    assert render_click(view, "work") =~ ~s(<p id="work">0</p>)
  end

  test "past exp its components take no more events either" do
    {:ok, view, _html} =
      build_conn() |> put_identity(sub: "u1", exp: nil) |> live("/bare/long-grace")

    view |> element("#count") |> render_click()
    assert view |> element("#count") |> render() =~ ">1</p>"

    {:ok, view, _html} =
      build_conn()
      |> put_identity(sub: "u1", exp: System.os_time(:second))
      |> live("/bare/long-grace")

    assert_push_event(view, "agentspaces:expired", _)
    view |> element("#count") |> render_click()
    assert view |> element("#count") |> render() =~ ">0</p>"
  end

  test "a LiveView outside the router reloads through the sign-in without a path" do
    conn = build_conn() |> put_identity(sub: "u1", exp: System.os_time(:second))
    {:ok, view, html} = live_isolated(conn, AshAuthentication.AgentSpaces.TestWeb.Isolated)

    assert html =~ "u1"
    assert_push_event(view, "agentspaces:expired", _)
    assert_redirect(view, "/_portal/start", 1_000)
  end

  test "other messages pass on to the LiveView" do
    {:ok, view, _html} = build_conn() |> put_identity(sub: "u1") |> live("/bare/short")
    send(view.pid, :unrelated)
    assert render(view) =~ ~s(<p id="user">u1</p>)
  end

  test "a failing database answers 503" do
    conn = build_conn() |> put_identity(sub: "u1")
    assert_error_sent(503, fn -> get(conn, "/bare/unreachable") end)
  end

  test "never takes the service kind" do
    assert_raise ArgumentError, ~r/never takes kind :service/, fn ->
      AshAuthentication.AgentSpaces.LiveSession.on_mount(
        [resource: TestUser, kinds: [:service]],
        %{},
        %{},
        %Phoenix.LiveView.Socket{}
      )
    end
  end

  test "an identity without exp never expires" do
    {:ok, view, _html} =
      build_conn() |> put_identity(sub: "u1", exp: nil) |> live("/bare/short")

    refute_push_event(view, "agentspaces:expired", %{}, 100)
  end

  test "the socket needs x_headers in its connect_info" do
    conn =
      Plug.Conn.put_private(build_conn() |> put_identity(sub: "u1"), :live_view_connect_info, %{})

    assert %ArgumentError{message: message} = catch_refused(fn -> live(conn, "/bare") end)
    assert message =~ "connect_info: [:x_headers"
  end

  describe "the dev stand-in for the edge" do
    setup do
      Application.put_env(:ash_authentication_agentspaces, DevEdge,
        identity: [sub: "dev-user", email: "dev@example.com"]
      )

      on_exit(fn -> Application.delete_env(:ash_authentication_agentspaces, DevEdge) end)
    end

    test "gives the socket its identity, whatever the upgrade brings" do
      conn = build_conn() |> put_identity(sub: "u1") |> upgrade_headers(header(sub: "intruder"))
      {:ok, view, _html} = live(conn, "/bare")
      assert render(view) =~ ~s(<p id="user">dev-user</p>)
    end
  end

  # What a LiveView's connected mount exited with, from the test's linked process.
  defp catch_refused(fun) do
    Process.flag(:trap_exit, true)

    try do
      fun.()
    catch
      :exit, {{%{__exception__: true} = error, _stack}, _} -> error
      :exit, {%{__exception__: true} = error, _} -> error
      :exit, {%{reason: "reload"} = reload, _} -> reload
    after
      Process.flag(:trap_exit, false)
    end
  end
end
