defmodule Mix.Tasks.AshAuthenticationAgentspaces.InstallTest do
  # Igniter's test projects run tasks in this VM, sharing Mix's state: not async.
  use ExUnit.Case, async: false

  import Igniter.Test

  @task "ash_authentication_agentspaces.install"

  # A fresh `mix phx.new` app with Ash and AshPostgres installed, as `mix igniter.new
  # --with phx.new --install ash,ash_postgres` makes it.
  defp phoenix_ash_project do
    phx_test_project(app_name: :shop)
    # Igniter's test mode matches only absolute globs, which include_all_elixir_files/1
    # isn't: load the project's files, so that the router and endpoint are found.
    |> include_all()
    |> Igniter.compose_task("ash.install", ["--yes"])
    |> Igniter.compose_task("ash_postgres.install", ["--yes"])
    |> apply_igniter!()
    |> include_all()
  end

  defp include_all(igniter),
    do: Igniter.include_glob(igniter, Path.expand("{lib,test,config,assets}/**/*.{ex,exs,js}"))

  defp install(igniter, argv \\ []) do
    igniter
    |> Igniter.compose_task(@task, argv)
  end

  defp set_content(igniter, path, content),
    do: Igniter.update_file(igniter, path, &Rewrite.Source.update(&1, :content, content))

  defp content(igniter, path) do
    igniter.rewrite |> Rewrite.source!(path) |> Rewrite.Source.get(:content)
  end

  describe "a fresh Phoenix app with Ash" do
    setup do
      {:ok, igniter: phoenix_ash_project() |> install()}
    end

    test "makes the user resource with the strategy, its attributes and identities", %{
      igniter: igniter
    } do
      user = content(igniter, "lib/shop/accounts/user.ex")

      assert user =~ "extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]"
      assert user =~ ~r/agentspaces do\s+#[^\n]*\n\s+#[^\n]*\n\s+register\(?:always\)?/
      assert user =~ "attribute :portal_sub, :string, allow_nil?: false, public?: true"
      assert user =~ "attribute :email, :ci_string, public?: true"
      assert user =~ "attribute :name, :string, public?: true"
      assert user =~ "attribute :locale, :string, public?: true"
      assert user =~ "identity :unique_portal_sub, [:portal_sub]"
      assert user =~ "identity :unique_email, [:email]"
      assert user =~ ~r/repo[ (]Shop\.Repo/

      assert content(igniter, "lib/shop/accounts.ex") =~ "resource Shop.Accounts.User"
      assert content(igniter, "config/config.exs") =~ "ash_domains: [Shop.Accounts]"
      # The email is a ci_string.
      assert content(igniter, "lib/shop/repo.ex") =~ ~s(["ash-functions", "citext"])
      assert_has_task(igniter, "ash.codegen", ["add_agentspaces_auth"])
    end

    test "signs requests in in the browser pipeline, and answers sign-up approvals", %{
      igniter: igniter
    } do
      router = content(igniter, "lib/shop_web/router.ex")

      assert router =~
               ~r/pipeline :browser do.*plug AshAuthentication.AgentSpaces.Plug, resource: Shop.Accounts.User\n  end/s

      assert router =~
               ~r/forward AshAuthentication.AgentSpaces.SignupPlug.path\(\),\s+AshAuthentication.AgentSpaces.SignupPlug,\s+resource: Shop.Accounts.User/
    end

    test "gives the LiveView socket the upgrade's headers, and the dev stand-in for the edge",
         %{igniter: igniter} do
      endpoint = content(igniter, "lib/shop_web/endpoint.ex")

      assert endpoint =~ "websocket: [connect_info: [:x_headers, session: @session_options]]"
      # Long-polling has no upgrade headers to add.
      assert endpoint =~ "longpoll: [connect_info: [session: @session_options]]"

      assert endpoint =~
               ~r/if code_reloading\? do\n.*\n\s+plug AshAuthentication.AgentSpaces.DevEdge/

      assert content(igniter, "config/dev.exs") =~
               ~s(config :ash_authentication_agentspaces, AshAuthentication.AgentSpaces.DevEdge,\n  identity: [sub: "dev-user", email: "dev@example.com", name: "Dev shop"])
    end

    test "every LiveView signs in from its socket, its components stop at expiry, and the browser reconnects",
         %{
           igniter: igniter
         } do
      assert content(igniter, "lib/shop_web.ex") =~
               ~r/def live_view do\s+quote do\s+use[ (]Phoenix.LiveView\)?\s+on_mount[ (]\{AshAuthentication.AgentSpaces.LiveSession, resource: Shop.Accounts.User\}/

      # A stateful component's own events stop at expiry too.
      assert content(igniter, "lib/shop_web.ex") =~
               ~r/def live_component do\s+quote do\s+use[ (]Phoenix.LiveComponent\)?\s+use[ (]AshAuthentication.AgentSpaces.LiveComponent\)?\n/

      js = content(igniter, "assets/js/app.js")
      assert js =~ ~s(import {reconnectOnExpiry} from "ash_authentication_agentspaces"\n)
      assert js =~ ~r/liveSocket.connect\(\)\n\n.*\nreconnectOnExpiry\(liveSocket\)\n/
    end

    test "listens on loopback in production, and warns at boot when not", %{igniter: igniter} do
      runtime = content(igniter, "config/runtime.exs")
      assert runtime =~ "ip: {127, 0, 0, 1}"
      refute runtime =~ "ip: {0, 0, 0, 0, 0, 0, 0, 0}"

      assert content(igniter, "lib/shop/application.ex") =~
               ~r/ShopWeb.Endpoint,\n\s+\{AshAuthentication.AgentSpaces.LoopbackCheck, ShopWeb.Endpoint\}/
    end

    test "signs ConnCase's requests in as a test user", %{igniter: igniter} do
      conn_case = content(igniter, "test/support/conn_case.ex")

      assert conn_case =~
               "import Phoenix.ConnTest\n      import AshAuthentication.AgentSpaces.Test\n"

      assert conn_case =~
               "AshAuthentication.AgentSpaces.Test.put_identity(Phoenix.ConnTest.build_conn(),"

      assert conn_case =~ ~s(sub: "test-user")
      assert conn_case =~ "{:ok, conn: conn}"
      refute conn_case =~ ~r/ +\n/
    end

    test "imports the package's formatter rules", %{igniter: igniter} do
      assert content(igniter, ".formatter.exs") =~ ":ash_authentication_agentspaces"
    end

    test "leaves no notices, warnings or issues", %{igniter: igniter} do
      assert igniter.issues == []
      assert igniter.warnings == []
      refute Enum.any?(igniter.notices, &(&1 =~ "AshAuthentication.AgentSpaces"))
    end

    test "changes nothing when run again", %{igniter: igniter} do
      igniter
      |> apply_igniter!()
      |> include_all()
      |> install()
      |> assert_unchanged()
    end
  end

  test "adds the strategy to an existing user resource, its users without a sub kept" do
    igniter =
      phoenix_ash_project()
      |> Igniter.compose_task("ash.gen.domain", ["Shop.People", "--yes"])
      |> Igniter.compose_task("ash.gen.resource", [
        "Shop.People.Member",
        "--uuid-primary-key",
        "id",
        "--default-actions",
        "read",
        "--attribute",
        "email:string:public",
        "--extend",
        "postgres",
        "--yes"
      ])
      |> apply_igniter!()
      |> include_all()
      |> install(["--user", "Shop.People.Member", "--accounts", "Shop.People"])

    member = content(igniter, "lib/shop/people/member.ex")

    assert member =~
             "extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]"

    # Existing rows have no sub yet.
    assert member =~ "attribute :portal_sub, :string, public?: true"
    refute member =~ "attribute :email, :ci_string"
    assert member =~ "identity :unique_portal_sub, [:portal_sub]"

    assert content(igniter, "lib/shop_web/router.ex") =~
             "plug AshAuthentication.AgentSpaces.Plug, resource: Shop.People.Member"

    refute Rewrite.has_source?(igniter.rewrite, "lib/shop/accounts/user.ex")
  end

  test "makes the user resource in the domain it is given" do
    igniter =
      install(phoenix_ash_project(), ["--accounts", "Shop.Identity", "--user", "Shop.People.User"])

    assert content(igniter, "lib/shop/people/user.ex") =~ "domain: Shop.Identity"
    assert content(igniter, "lib/shop/identity.ex") =~ "resource Shop.People.User"
  end

  test "finds the endpoint's listener and the last import, whatever else the files hold" do
    igniter =
      phoenix_ash_project()
      |> set_content("config/runtime.exs", """
      import Config

      config :shop, :metrics, ip: {127, 0, 0, 1}

      if config_env() == :prod do
        config :shop, ShopWeb.Endpoint,
          http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: 4000]
      end
      """)
      |> set_content("assets/js/app.js", """
      import {Socket} from "phoenix"
      import {portalFetch} from "ash_authentication_agentspaces"
      import {
        LiveSocket
      } from "phoenix_live_view"

      let liveSocket = new LiveSocket("/live", Socket, {})
      liveSocket.connect()
      """)
      |> apply_igniter!()
      |> include_all()
      |> install()

    runtime = content(igniter, "config/runtime.exs")
    assert runtime =~ "config :shop, :metrics, ip: {127, 0, 0, 1}"
    assert runtime =~ ~r/ShopWeb.Endpoint,\s+http: \[ip: \{127, 0, 0, 1\}, port: 4000\]/s
    refute runtime =~ "{0, 0, 0, 0, 0, 0, 0, 0}"

    assert content(igniter, "assets/js/app.js") =~
             ~s(import {\n  LiveSocket\n} from "phoenix_live_view"\nimport {reconnectOnExpiry} from "ash_authentication_agentspaces"\n)

    assert content(igniter, "assets/js/app.js") =~
             ~r/liveSocket.connect\(\)\n\n.*\nreconnectOnExpiry\(liveSocket\)\n/

    refute Enum.any?(igniter.notices, &(&1 =~ "AshAuthentication.AgentSpaces"))
  end

  test "an app.js that imports reconnectOnExpiry already gets only the call" do
    igniter =
      phoenix_ash_project()
      |> set_content("assets/js/app.js", """
      import {Socket} from "phoenix"
      import {LiveSocket} from "phoenix_live_view"
      import {portalFetch, reconnectOnExpiry} from "ash_authentication_agentspaces"

      let liveSocket = new LiveSocket("/live", Socket, {})
      liveSocket.connect()
      """)
      |> apply_igniter!()
      |> include_all()
      |> install()

    js = content(igniter, "assets/js/app.js")

    assert js =~
             ~s(import {portalFetch, reconnectOnExpiry} from "ash_authentication_agentspaces"\n)

    assert length(String.split(js, ~r/\breconnectOnExpiry\b/)) == 3
    assert js =~ ~r/liveSocket.connect\(\)\n\n.*\nreconnectOnExpiry\(liveSocket\)\n/
    refute Enum.any?(igniter.notices, &(&1 =~ "add to assets/js/app.js"))
  end

  test "leaves a notice when only another listener is on loopback, or an import never ends" do
    igniter =
      phoenix_ash_project()
      |> set_content("config/runtime.exs", """
      import Config

      config :shop, :metrics, ip: {127, 0, 0, 1}
      config :shop, ShopWeb.Endpoint, http: [ip: {10, 0, 0, 1}]
      """)
      |> set_content("assets/js/app.js", """
      import {
        LiveSocket
      liveSocket.connect()
      """)
      |> apply_igniter!()
      |> include_all()
      |> install()

    assert_has_notice(igniter, &(&1 =~ "listen on 127.0.0.1 only in\nproduction"))
    assert_has_notice(igniter, &(&1 =~ "add to assets/js/app.js, after liveSocket.connect()"))
    assert content(igniter, "config/runtime.exs") =~ "ip: {10, 0, 0, 1}"
  end

  test "says what to add by hand where a file is shaped otherwise" do
    igniter =
      phoenix_ash_project()
      |> Igniter.update_file("assets/js/app.js", fn source ->
        Rewrite.Source.update(source, :content, "// no LiveView here\n")
      end)
      |> Igniter.update_file("config/runtime.exs", fn source ->
        Rewrite.Source.update(source, :content, "import Config\n")
      end)
      |> Igniter.update_file("test/support/conn_case.ex", fn source ->
        Rewrite.Source.update(source, :content, "defmodule ShopWeb.ConnCase do\nend\n")
      end)
      |> apply_igniter!()
      |> include_all()
      |> install()

    assert_has_notice(igniter, &(&1 =~ "add to assets/js/app.js, after liveSocket.connect()"))
    assert_has_notice(igniter, &(&1 =~ "listen on 127.0.0.1 only in\nproduction"))
    assert_has_notice(igniter, &(&1 =~ "tests sign in with"))
    assert content(igniter, "assets/js/app.js") == "// no LiveView here\n"
  end

  test "says what to add by hand to a router, endpoint and web module shaped otherwise" do
    igniter =
      phoenix_ash_project()
      |> set_content("lib/shop_web/router.ex", """
      defmodule ShopWeb.Router do
        use Phoenix.Router
      end
      """)
      |> set_content("lib/shop_web.ex", """
      defmodule ShopWeb do
        def router do
          quote do
            use Phoenix.Router
          end
        end
      end
      """)
      |> Igniter.update_file("lib/shop_web/endpoint.ex", fn source ->
        Rewrite.Source.update(
          source,
          :content,
          source
          |> Rewrite.Source.get(:content)
          |> String.replace(
            "websocket: [connect_info: [session: @session_options]]",
            "websocket: [connect_info: []]"
          )
        )
      end)
      |> apply_igniter!()
      |> include_all()
      |> install()

    assert_has_notice(igniter, &(&1 =~ "has no :browser pipeline"))

    assert content(igniter, "lib/shop_web/router.ex") =~
             "forward AshAuthentication.AgentSpaces.SignupPlug.path()"

    assert Enum.any?(igniter.warnings, &(&1 =~ "to your LiveViews"))
    assert Enum.any?(igniter.warnings, &(&1 =~ "to your LiveComponents"))

    assert content(igniter, "lib/shop_web/endpoint.ex") =~
             "websocket: [connect_info: [:x_headers]]"
  end

  test "without an endpoint it says what the endpoint needs, and leaves runtime.exs alone" do
    igniter =
      phoenix_ash_project()
      |> Igniter.rm("lib/shop_web/endpoint.ex")
      |> apply_igniter!()
      |> include_all()
      |> install()

    assert_has_notice(igniter, &(&1 =~ "no endpoint found"))
    assert content(igniter, "config/runtime.exs") =~ "ip: {0, 0, 0, 0, 0, 0, 0, 0}"
  end

  test "without Phoenix it makes the resource and says to add the plug" do
    igniter =
      test_project(app_name: :shop)
      |> Igniter.compose_task("ash.install", ["--yes"])
      |> apply_igniter!()
      |> install()

    assert content(igniter, "lib/shop/accounts/user.ex") =~
             "AshAuthentication.Strategy.AgentSpaces"

    assert_has_notice(igniter, &(&1 =~ "no Phoenix router found"))
  end
end
