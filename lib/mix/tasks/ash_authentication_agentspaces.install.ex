if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.AshAuthenticationAgentspaces.Install do
    @example "mix igniter.install ash_authentication_agentspaces"

    @shortdoc "Signs in an app's users from the identity an AgentSpaces web portal passes on"

    @moduledoc """
    #{@shortdoc}

    ```bash
    #{@example}
    # or, with the package already in the deps:
    mix ash_authentication_agentspaces.install
    ```

    It sets up, each step only when it is not there yet:

      * the user resource (`MyApp.Accounts.User`, made when absent, in its domain) with the
        `agentspaces` strategy (`register :always`), the `portal_sub`, `email`, `name` and
        `locale` attributes and their identities, and the migration (`ash.codegen`);
      * the router: `AshAuthentication.AgentSpaces.Plug` in the `:browser` pipeline, and
        the sign-up approval route (`AshAuthentication.AgentSpaces.SignupPlug`);
      * the endpoint: `:x_headers` in the LiveView socket's `connect_info`, and the
        development stand-in for the edge (`AshAuthentication.AgentSpaces.DevEdge`) with
        its identity in `config/dev.exs`;
      * every LiveView (the web module's `live_view`) signs in with
        `AshAuthentication.AgentSpaces.LiveSession`, every LiveComponent (the web module's
        `live_component`) stops its own events when the identity expires
        (`AshAuthentication.AgentSpaces.LiveComponent`), and `assets/js/app.js` reconnects
        the socket then;
      * `config/runtime.exs` listens on `127.0.0.1` only, and the application warns at
        boot when it doesn't (`AshAuthentication.AgentSpaces.LoopbackCheck`);
      * `ConnCase` signs its requests in as a test user
        (`AshAuthentication.AgentSpaces.Test.put_identity/2`).

    A step it can't do (a file shaped differently than `mix phx.new` writes it) is left
    as a notice with what to add by hand.

    ## Options

      * `--accounts`, `-a`: the domain, `<App>.Accounts` by default
      * `--user`, `-u`: the user resource, `<domain>.User` by default
    """

    use Igniter.Mix.Task

    @live_session AshAuthentication.AgentSpaces.LiveSession
    @live_component AshAuthentication.AgentSpaces.LiveComponent
    @plug AshAuthentication.AgentSpaces.Plug

    @impl Igniter.Mix.Task
    def info(_argv, _composing_task) do
      %Igniter.Mix.Task.Info{
        group: :ash,
        example: @example,
        schema: [accounts: :string, user: :string],
        aliases: [a: :accounts, u: :user]
      }
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      accounts =
        case igniter.args.options[:accounts] do
          nil -> Igniter.Project.Module.module_name(igniter, "Accounts")
          name -> Igniter.Project.Module.parse(name)
        end

      user =
        case igniter.args.options[:user] do
          nil -> Module.concat(accounts, User)
          name -> Igniter.Project.Module.parse(name)
        end

      {exists?, igniter} = Igniter.Project.Module.module_exists(igniter, user)

      igniter
      |> Igniter.Project.Formatter.import_dep(:ash_authentication_agentspaces)
      |> Igniter.Project.Formatter.add_formatter_plugin(Spark.Formatter)
      |> user_resource(accounts, user, exists?)
      |> Ash.Igniter.codegen("add_agentspaces_auth")
      |> phoenix(user)
      |> dev_identity()
      |> conn_case()
    end

    # --- the user resource ------------------------------------------------------------

    defp user_resource(igniter, accounts, user, exists?) do
      igniter
      |> create_user(accounts, user, exists?)
      |> Igniter.compose_task("ash.extend", [
        inspect(user),
        "AshAuthentication,AshAuthentication.Strategy.AgentSpaces"
      ])
      |> Ash.Resource.Igniter.add_new_attribute(
        user,
        :portal_sub,
        # An existing resource may have users already: they get their sub on their next
        # sign-in (or by email, with link_by_email?).
        if exists? do
          "attribute :portal_sub, :string, public?: true"
        else
          "attribute :portal_sub, :string, allow_nil?: false, public?: true"
        end
      )
      |> Ash.Resource.Igniter.add_new_attribute(
        user,
        :email,
        "attribute :email, :ci_string, public?: true"
      )
      |> Ash.Resource.Igniter.add_new_attribute(
        user,
        :name,
        "attribute :name, :string, public?: true"
      )
      |> Ash.Resource.Igniter.add_new_attribute(
        user,
        :locale,
        "attribute :locale, :string, public?: true"
      )
      |> Ash.Resource.Igniter.add_new_identity(
        user,
        :unique_portal_sub,
        "identity :unique_portal_sub, [:portal_sub]"
      )
      |> Ash.Resource.Igniter.add_new_identity(
        user,
        :unique_email,
        "identity :unique_email, [:email]"
      )
      |> add_strategy(user, """
      agentspaces do
        # Anyone the portal lets in gets a user on their first request. With :approved,
        # only people whose sign-up this app approved (the approve_signup action) do.
        register :always
      end
      """)
    end

    # AshAuthentication.Igniter.add_new_strategy/5 finds strategies by name only once the
    # resource is compiled: look for the entity in the source instead.
    defp add_strategy(igniter, user, contents) do
      {:ok, {igniter, _source, zipper}} = Igniter.Project.Module.find_module(igniter, user)

      case Igniter.Code.Function.move_to_function_call(zipper, :agentspaces, [0, 1, 2]) do
        {:ok, _} -> igniter
        :error -> AshAuthentication.Igniter.add_strategy(igniter, user, contents)
      end
    end

    defp create_user(igniter, _accounts, _user, true), do: igniter

    defp create_user(igniter, accounts, user, false) do
      {igniter, resource_args} = data_layer(igniter)

      igniter
      |> Igniter.compose_task(
        "ash.gen.domain",
        [inspect(accounts), "--ignore-if-exists"] ++ resource_args
      )
      |> Igniter.compose_task(
        "ash.gen.resource",
        [
          inspect(user),
          "--domain",
          inspect(accounts),
          "--uuid-primary-key",
          "id",
          "--default-actions",
          "read"
        ] ++ resource_args
      )
    end

    # The email is a ci_string: Postgres needs citext.
    cond do
      Code.ensure_loaded?(AshPostgres.Igniter) ->
        defp data_layer(igniter) do
          {igniter, repo} =
            AshPostgres.Igniter.select_repo(igniter,
              generate?: true,
              yes: igniter.args.options[:yes]
            )

          {AshPostgres.Igniter.add_postgres_extension(igniter, repo, "citext"),
           ["--repo", inspect(repo), "--extend", "postgres"]}
        end

      Code.ensure_loaded?(AshSqlite.Igniter) ->
        defp data_layer(igniter) do
          {igniter, repo} =
            AshSqlite.Igniter.select_repo(igniter,
              generate?: true,
              yes: igniter.args.options[:yes]
            )

          {igniter, ["--repo", inspect(repo), "--extend", "sqlite"]}
        end

      true ->
        defp data_layer(igniter), do: {igniter, []}
    end

    # --- Phoenix ------------------------------------------------------------------------

    defp phoenix(igniter, user) do
      case Igniter.Libs.Phoenix.select_router(igniter) do
        {igniter, nil} ->
          Igniter.add_notice(igniter, """
          AshAuthentication.AgentSpaces: no Phoenix router found. Add the plug to your
          pipelines by hand (see AshAuthentication.AgentSpaces.Plug).
          """)

        {igniter, router} ->
          {igniter, endpoint} = Igniter.Libs.Phoenix.select_endpoint(igniter, router)
          {igniter, web} = Igniter.Libs.Phoenix.web_module_for_router(igniter, router)

          igniter
          |> router(router, user)
          |> endpoint(endpoint)
          |> live_views(web, user)
          |> live_components(web)
          |> app_js()
          |> loopback_check(endpoint)
          |> runtime_loopback(endpoint)
      end
    end

    defp router(igniter, router, user) do
      {igniter, browser?} = Igniter.Libs.Phoenix.has_pipeline(igniter, router, :browser)

      igniter
      |> then(fn igniter ->
        cond do
          not browser? ->
            Igniter.add_notice(igniter, """
            AshAuthentication.AgentSpaces: #{inspect(router)} has no :browser pipeline. Add
            `plug #{inspect(@plug)}, resource: #{inspect(user)}` to the pipelines of your
            signed-in routes.
            """)

          module_contains?(igniter, router, @plug) ->
            igniter

          true ->
            Igniter.Libs.Phoenix.append_to_pipeline(
              igniter,
              :browser,
              "plug #{inspect(@plug)}, resource: #{inspect(user)}",
              router: router
            )
        end
      end)
      |> Igniter.Project.Module.find_and_update_module!(router, fn zipper ->
        if contains?(zipper, AshAuthentication.AgentSpaces.SignupPlug) do
          {:ok, zipper}
        else
          # The sign-up approval call, outside the signed-in pipelines: the plug takes the
          # auth service's `service` identity only. select_router found the router by this
          # same `use`.
          {:ok, zipper} = Igniter.Libs.Phoenix.move_to_router_use(igniter, zipper)

          {:ok,
           Igniter.Code.Common.add_code(
             zipper,
             """
             # The portal asks the app to approve sign-ups here (AshAuthentication.AgentSpaces.SignupPlug).
             forward AshAuthentication.AgentSpaces.SignupPlug.path(),
                     AshAuthentication.AgentSpaces.SignupPlug,
                     resource: #{inspect(user)}
             """,
             placement: :after
           )}
        end
      end)
    end

    defp endpoint(igniter, nil) do
      Igniter.add_notice(igniter, """
      AshAuthentication.AgentSpaces: no endpoint found. Add :x_headers to the LiveView
      socket's connect_info, and plug AshAuthentication.AgentSpaces.DevEdge in development.
      """)
    end

    defp endpoint(igniter, endpoint) do
      igniter
      |> Igniter.Project.Module.find_and_update_module!(endpoint, &x_headers/1)
      |> Igniter.Project.Module.find_and_update_module!(endpoint, &dev_edge/1)
    end

    # socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [...]]: the hook
    # reads the identity from the socket's own upgrade.
    defp x_headers(zipper) do
      with {:ok, socket} <-
             Igniter.Code.Function.move_to_function_call_in_current_scope(
               zipper,
               :socket,
               [2, 3],
               &Igniter.Code.Function.argument_equals?(&1, 1, Phoenix.LiveView.Socket)
             ),
           {:ok, connect_info} <- connect_info(socket) do
        if Enum.any?(connect_info.node, &(unwrap(&1) == :x_headers)) do
          {:ok, zipper}
        else
          {:ok,
           connect_info
           |> Sourceror.Zipper.down()
           |> case do
             nil -> Sourceror.Zipper.replace(connect_info, [:x_headers])
             first -> Sourceror.Zipper.insert_left(first, :x_headers) |> Sourceror.Zipper.up()
           end
           |> Sourceror.Zipper.topmost()}
        end
      else
        _ ->
          {:warning,
           "AshAuthentication.AgentSpaces: add :x_headers to the LiveView socket's connect_info in the endpoint by hand: socket \"/live\", Phoenix.LiveView.Socket, websocket: [connect_info: [:x_headers, session: @session_options]]"}
      end
    end

    defp connect_info(socket) do
      with {:ok, opts} <- Igniter.Code.Function.move_to_nth_argument(socket, 2),
           {:ok, websocket} <- Igniter.Code.Keyword.get_key(opts, :websocket),
           {:ok, connect_info} <- Igniter.Code.Keyword.get_key(websocket, :connect_info),
           true <- is_list(connect_info.node) || :error do
        {:ok, connect_info}
      end
    end

    defp unwrap({:__block__, _, [value]}), do: value
    defp unwrap(value), do: value

    # The development stand-in for the edge, among the endpoint's code-reloading plugs.
    defp dev_edge(zipper) do
      if contains?(zipper, AshAuthentication.AgentSpaces.DevEdge) do
        {:ok, zipper}
      else
        with {:ok, block} <- code_reloading(zipper),
             {:ok, body} <- Igniter.Code.Common.move_to_do_block(block) do
          {:ok,
           Igniter.Code.Common.add_code(
             body,
             """
             # Stands in for the portal's edge on a laptop: the identity of config/dev.exs.
             plug AshAuthentication.AgentSpaces.DevEdge
             """,
             placement: :before
           )}
        else
          _ ->
            {:warning,
             "AshAuthentication.AgentSpaces: add `plug AshAuthentication.AgentSpaces.DevEdge` to the endpoint, in development only, before the router."}
        end
      end
    end

    # `if code_reloading? do`.
    defp code_reloading(zipper) do
      Igniter.Code.Common.move_to(zipper, fn z ->
        match?({:if, _, [{:code_reloading?, _, _} | _]}, z.node)
      end)
    end

    # Every LiveView re-checks the identity on its socket: the web module's `live_view`.
    defp live_views(igniter, web, user) do
      code = "on_mount {#{inspect(@live_session)}, resource: #{inspect(user)}}"

      Igniter.Project.Module.find_and_update_module!(igniter, web, fn zipper ->
        if contains?(zipper, @live_session) do
          {:ok, zipper}
        else
          with {:ok, live_view} <- Igniter.Code.Function.move_to_def(zipper, :live_view, 0),
               {:ok, use} <-
                 Igniter.Code.Function.move_to_function_call(
                   live_view,
                   :use,
                   [1, 2],
                   &Igniter.Code.Function.argument_equals?(&1, 0, Phoenix.LiveView)
                 ) do
            {:ok, Igniter.Code.Common.add_code(use, code, placement: :after)}
          else
            _ ->
              {:warning,
               "AshAuthentication.AgentSpaces: add `#{code}` to your LiveViews (or the web module's live_view) by hand."}
          end
        end
      end)
    end

    # A stateful component's own events bypass the LiveView's hooks: every component stops
    # them at expiry itself, from the web module's `live_component`.
    defp live_components(igniter, web) do
      code = "use #{inspect(@live_component)}"

      Igniter.Project.Module.find_and_update_module!(igniter, web, fn zipper ->
        if contains?(zipper, @live_component) do
          {:ok, zipper}
        else
          with {:ok, live_component} <-
                 Igniter.Code.Function.move_to_def(zipper, :live_component, 0),
               {:ok, use} <-
                 Igniter.Code.Function.move_to_function_call(
                   live_component,
                   :use,
                   [1, 2],
                   &Igniter.Code.Function.argument_equals?(&1, 0, Phoenix.LiveComponent)
                 ) do
            {:ok, Igniter.Code.Common.add_code(use, code, placement: :after)}
          else
            _ ->
              {:warning,
               "AshAuthentication.AgentSpaces: add `#{code}` to your LiveComponents (or the web module's live_component) by hand."}
          end
        end
      end)
    end

    defp app_js(igniter) do
      edit(
        igniter,
        "assets/js/app.js",
        "reconnectOnExpiry(liveSocket)",
        fn content ->
          with [_, _ | _] = parts <- String.split(content, "liveSocket.connect()\n", parts: 2),
               {:ok, content} <- add_import(Enum.join(parts, "liveSocket.connect()\n")) do
            {:ok,
             String.replace(
               content,
               "liveSocket.connect()\n",
               """
               liveSocket.connect()

               // When the portal identity expires, refresh it and reconnect through the edge.
               reconnectOnExpiry(liveSocket)
               """,
               global: false
             )}
          else
            _ -> :error
          end
        end,
        """
        AshAuthentication.AgentSpaces: add to assets/js/app.js, after liveSocket.connect():

            import {reconnectOnExpiry} from "ash_authentication_agentspaces"
            reconnectOnExpiry(liveSocket)
        """
      )
    end

    # After the last import declaration, also one over several lines; an import whose end
    # can't be found leaves the file to the notice. An app.js that imports reconnectOnExpiry
    # already keeps its import: a second binding of it would not build.
    defp add_import(content) do
      if content =~
           ~r/^import\s*\{[^}]*\breconnectOnExpiry\b[^}]*\}\s*from\s*["']ash_authentication_agentspaces["']/m,
         do: {:ok, content},
         else: insert_import(String.split(content, "\n"))
    end

    defp insert_import(lines) do
      with [_ | _] = starts <- import_starts(lines),
           {:ok, last} <- import_end(lines, List.last(starts)) do
        {:ok,
         lines
         |> List.insert_at(
           last + 1,
           ~s|import {reconnectOnExpiry} from "ash_authentication_agentspaces"|
         )
         |> Enum.join("\n")}
      else
        _ -> :error
      end
    end

    defp import_starts(lines) do
      for {line, index} <- Enum.with_index(lines), line =~ ~r/^import[\s{*"']/, do: index
    end

    # The line that ends the declaration starting at `start`: its module specifier.
    defp import_end(lines, start) do
      lines
      |> Enum.with_index()
      |> Enum.drop(start)
      |> Enum.find_value(:error, fn {line, index} ->
        if line =~ ~r/(^import\s*|\bfrom\s*)(["'])[^"']*\2\s*;?\s*(\/\/.*)?$/,
          do: {:ok, index}
      end)
    end

    defp loopback_check(igniter, nil), do: igniter

    defp loopback_check(igniter, endpoint) do
      Igniter.Project.Application.add_new_child(
        igniter,
        {AshAuthentication.AgentSpaces.LoopbackCheck, {:code, endpoint}},
        after: [endpoint]
      )
    end

    # --- config and tests ----------------------------------------------------------------

    # The edge reaches the app on loopback; nothing else may (the header is trusted). The
    # endpoint's own `http: [ip: ...]` in runtime.exs: the IPv6 wildcard `mix phx.new`
    # writes becomes loopback; anything else but loopback (or none) is left to the notice.
    @runtime "config/runtime.exs"
    @wildcard "{0, 0, 0, 0, 0, 0, 0, 0}"
    @loopback "{127, 0, 0, 1}"

    defp runtime_loopback(igniter, nil), do: igniter

    defp runtime_loopback(igniter, endpoint) do
      {igniter, ips} =
        if Igniter.exists?(igniter, @runtime) do
          igniter = Igniter.include_existing_file(igniter, @runtime)

          ips =
            igniter.rewrite
            |> Rewrite.source!(@runtime)
            |> Rewrite.Source.get(:quoted)
            |> Sourceror.Zipper.zip()
            |> endpoint_ips(endpoint)
            |> Enum.map(&Sourceror.to_string(Sourceror.Zipper.node(&1)))

          {igniter, ips}
        else
          {igniter, []}
        end

      cond do
        ips != [] and Enum.all?(ips, &(&1 == @loopback)) ->
          igniter

        ips != [] and Enum.all?(ips, &(&1 in [@loopback, @wildcard])) ->
          Igniter.update_elixir_file(igniter, @runtime, &{:ok, to_loopback(&1, endpoint)})

        true ->
          Igniter.add_notice(igniter, """
          AshAuthentication.AgentSpaces: make the endpoint listen on 127.0.0.1 only in
          production (http: [ip: {127, 0, 0, 1}]): the identity header can be trusted only
          because the portal's edge is the only way in.
          """)
      end
    end

    # The `ip` of every `config :app, Endpoint, http: [ip: ...]`.
    defp endpoint_ips(zipper, endpoint) do
      zipper
      |> Igniter.Code.Common.find_all(&Igniter.Code.Function.function_call?(&1, :config, 3))
      |> Enum.filter(&Igniter.Code.Function.argument_equals?(&1, 1, endpoint))
      |> Enum.flat_map(fn config ->
        with {:ok, options} <- Igniter.Code.Function.move_to_nth_argument(config, 2),
             {:ok, http} <- Igniter.Code.Keyword.get_key(options, :http),
             {:ok, ip} <- Igniter.Code.Keyword.get_key(http, :ip) do
          [ip]
        else
          _ -> []
        end
      end)
    end

    defp to_loopback(zipper, endpoint) do
      case zipper
           |> endpoint_ips(endpoint)
           |> Enum.find(&(Sourceror.to_string(Sourceror.Zipper.node(&1)) == @wildcard)) do
        nil ->
          zipper

        ip ->
          ip
          |> Igniter.Code.Common.replace_code(@loopback)
          |> Sourceror.Zipper.topmost()
          |> to_loopback(endpoint)
      end
    end

    defp dev_identity(igniter) do
      app = Igniter.Project.Application.app_name(igniter)

      Igniter.Project.Config.configure_new(
        igniter,
        "dev.exs",
        :ash_authentication_agentspaces,
        [AshAuthentication.AgentSpaces.DevEdge, :identity],
        sub: "dev-user",
        email: "dev@example.com",
        name: "Dev #{app}"
      )
    end

    defp conn_case(igniter) do
      path = "test/support/conn_case.ex"

      edit(
        igniter,
        path,
        "AshAuthentication.AgentSpaces.Test",
        fn content ->
          if content =~ "{:ok, conn: Phoenix.ConnTest.build_conn()}" and
               content =~ "import Phoenix.ConnTest\n" do
            {:ok,
             content
             |> String.replace(
               "import Phoenix.ConnTest\n",
               "import Phoenix.ConnTest\n      import AshAuthentication.AgentSpaces.Test\n",
               global: false
             )
             |> String.replace(
               "{:ok, conn: Phoenix.ConnTest.build_conn()}",
               Enum.join(
                 [
                   "# Requests come from a signed-in user, as the portal's edge passes them on;",
                   "# Phoenix.ConnTest.build_conn() for one without.",
                   "conn =",
                   "  AshAuthentication.AgentSpaces.Test.put_identity(Phoenix.ConnTest.build_conn(),",
                   ~s|    sub: "test-user",|,
                   ~s|    email: "test@example.com",|,
                   ~s|    name: "Test User"|,
                   "  )",
                   "",
                   "{:ok, conn: conn}"
                 ],
                 "\n    "
               )
               |> String.replace("\n    \n", "\n\n")
             )}
          else
            :error
          end
        end,
        """
        AshAuthentication.AgentSpaces: tests sign in with
        AshAuthentication.AgentSpaces.Test.put_identity(conn, sub: "test-user").
        """
      )
    end

    # --- helpers --------------------------------------------------------------------------

    # A text edit of a file phx.new wrote; done already when it holds `marker`, a notice
    # when the file is absent or shaped otherwise.
    defp edit(igniter, path, marker, fun, notice) do
      if Igniter.exists?(igniter, path) do
        Igniter.update_file(igniter, path, fn source ->
          content = Rewrite.Source.get(source, :content)

          cond do
            String.contains?(content, marker) ->
              source

            match?({:ok, _}, fun.(content)) ->
              {:ok, content} = fun.(content)
              Rewrite.Source.update(source, :content, content)

            true ->
              {:notice, notice}
          end
        end)
      else
        Igniter.add_notice(igniter, notice)
      end
    end

    defp module_contains?(igniter, module, needle) do
      {:ok, {_igniter, _source, zipper}} = Igniter.Project.Module.find_module(igniter, module)
      contains?(zipper, needle)
    end

    defp contains?(zipper, module) do
      zipper
      |> Sourceror.Zipper.topmost()
      |> Sourceror.Zipper.node()
      |> Macro.to_string()
      |> String.contains?(inspect(module))
    end
  end
else
  defmodule Mix.Tasks.AshAuthenticationAgentspaces.Install do
    @shortdoc "Signs in an app's users from the identity an AgentSpaces web portal passes on"
    @moduledoc @shortdoc
    use Mix.Task

    @impl Mix.Task
    def run(_argv) do
      Mix.shell().error("""
      The task 'ash_authentication_agentspaces.install' needs igniter.

      Add {:igniter, "~> 0.9"} to your deps, or run it as:

          mix igniter.install ash_authentication_agentspaces
      """)

      exit({:shutdown, 1})
    end
  end
end
