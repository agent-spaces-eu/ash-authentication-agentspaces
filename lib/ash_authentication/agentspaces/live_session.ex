if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule AshAuthentication.AgentSpaces.LiveSession do
    @moduledoc """
    An `on_mount` hook that signs a LiveView's user in from the identity header of the
    socket's own upgrade, not from the session the page load left: a user disabled or
    signed out between the page load and the socket's connect gets no socket.

    ```elixir
    # the router
    live_session :signed_in,
      on_mount: [{AshAuthentication.AgentSpaces.LiveSession, resource: MyApp.Accounts.User}] do
      live "/", DashboardLive
    end

    # the endpoint: the socket must see the upgrade's x- headers
    socket "/live", Phoenix.LiveView.Socket,
      websocket: [connect_info: [:x_headers, session: @session_options]]
    ```

    and in `assets/js/app.js`, after `liveSocket.connect()`:

    ```js
    import {reconnectOnExpiry} from "ash_authentication_agentspaces"
    reconnectOnExpiry(liveSocket)
    ```

    The dead (HTTP) render takes the user `AshAuthentication.AgentSpaces.Plug` set in the
    pipeline when its identity is of a kind this live session takes, and otherwise signs in
    from the request's header under this live session's own options (no plug, an
    anonymous visitor of the pipeline, a kind only the pipeline takes). The
    connected mount always signs in from the socket's `x_headers`, and sets
    `@current_user` (after the resource's subject name) and `@agentspaces_identity`.

    The edge checks the identity only when the socket connects, so the hook ends the
    socket when the identity's `exp` passes: it pushes `agentspaces:expired`, on which
    `reconnectOnExpiry` refreshes the session (`POST /_portal/refresh`) and reconnects the
    socket through the edge, which passes a fresh identity or none. A page without that
    script is reloaded through the portal's sign-in (`/_portal/start`, a silent refresh)
    `:grace` milliseconds later. From `exp` on, the socket takes no more of the page's
    events; a stateful component's own events (`phx-target={@myself}`) stop too when its
    module uses `AshAuthentication.AgentSpaces.LiveComponent` (the installer adds it to the
    web module's `live_component`).

    Without a header the browser goes to the portal's sign-in, unless `allow_anonymous?`;
    a kind the live session doesn't take, or a user without access, raises
    `AshAuthentication.AgentSpaces.Refused` (`403`; `503` when the database failed).

    ## Options

      * `:resource` - the user resource (required).
      * `:strategy` - the strategy's name, when the resource has more than one of its kind.
      * `:kinds` - the kinds this live session takes. Default `[:session]`, a browser.
      * `:allow_anonymous?` - visitors without the header mount with `@current_user` set to
        `nil`. Default `false`.
      * `:assign` - the assign for the user. Default `:current_<subject name>`.
      * `:grace` - milliseconds after `exp` before a page that didn't reconnect is
        reloaded. Default `15_000`.
    """

    require Logger

    alias AshAuthentication.{AgentSpaces, Info}
    alias AshAuthentication.AgentSpaces.{DevEdge, Identity, Paths, Refused}
    alias Phoenix.{Component, LiveView}

    @default_grace 15_000
    @unset :__agentspaces_unset__

    @doc false
    def on_mount(opts, _params, _session, socket) when is_list(opts) do
      config = config(opts)

      if LiveView.connected?(socket) do
        authenticate(socket, identity(socket), config)
      else
        dead(socket, config)
      end
    end

    # sobelow_skip ["DOS.BinToAtom"]
    defp config(opts) do
      resource = Keyword.fetch!(opts, :resource)
      kinds = Keyword.get(opts, :kinds, [:session])

      if :service in kinds,
        do: raise(ArgumentError, "#{inspect(__MODULE__)} never takes kind :service")

      %{
        resource: resource,
        strategy: Keyword.get(opts, :strategy),
        kinds: kinds,
        allow_anonymous?: Keyword.get(opts, :allow_anonymous?, false),
        assign:
          Keyword.get_lazy(opts, :assign, fn ->
            :"current_#{Info.authentication_subject_name!(resource)}"
          end),
        grace: Keyword.get(opts, :grace, @default_grace)
      }
    end

    # The page load: the plug's user, when the pipeline had the plug and its identity is
    # one this live session takes. Anything else (no plug, an anonymous visitor, a kind the
    # pipeline takes and this live session doesn't) signs in from the request's header
    # again, under this live session's own checks.
    defp dead(socket, config) do
      socket =
        socket
        |> Component.assign_new(config.assign, fn -> @unset end)
        |> Component.assign_new(:agentspaces_identity, fn -> nil end)

      if plug_user?(socket.assigns, config),
        do: {:cont, socket},
        else: authenticate(socket, identity(socket), config)
    end

    defp plug_user?(assigns, config) do
      match?(%Identity{}, assigns.agentspaces_identity) and
        assigns.agentspaces_identity.kind in config.kinds and
        assigns[config.assign] not in [nil, @unset]
    end

    defp identity(socket) do
      if dev = DevEdge.live_identity(socket.endpoint) do
        {:ok, dev}
      else
        case LiveView.get_connect_info(socket, :x_headers) do
          nil ->
            raise ArgumentError, """
            #{inspect(__MODULE__)} needs the socket's x_headers: add :x_headers to the \
            LiveView socket's connect_info in #{inspect(socket.endpoint)}:

                socket "/live", Phoenix.LiveView.Socket,
                  websocket: [connect_info: [:x_headers, session: @session_options]]
            """

          headers ->
            Identity.from_headers(headers)
        end
      end
    end

    defp authenticate(socket, {:ok, %Identity{} = identity}, config) do
      if identity.kind in config.kinds do
        sign_in(socket, identity, config)
      else
        raise Refused,
          message: "#{identity.kind} identities are not accepted here",
          plug_status: 403
      end
    end

    defp authenticate(socket, {:error, _missing_or_invalid}, %{allow_anonymous?: true} = config) do
      {:cont,
       socket
       |> Component.assign(config.assign, nil)
       |> Component.assign(:agentspaces_identity, nil)}
    end

    defp authenticate(socket, {:error, _missing_or_invalid}, _config),
      do: {:halt, LiveView.redirect(socket, to: Paths.sign_in())}

    defp sign_in(socket, identity, config) do
      case AgentSpaces.sign_in(config.resource, identity, strategy: config.strategy) do
        {:ok, user} ->
          socket =
            socket
            |> Component.assign(config.assign, user)
            |> Component.assign(:agentspaces_identity, identity)

          {:cont,
           if(LiveView.connected?(socket),
             do: expire(socket, identity, config),
             else: socket
           )}

        {:error, error} ->
          if AgentSpaces.Plug.retry?(error) do
            Logger.error(
              "AshAuthentication.AgentSpaces: sign-in failed: " <> Exception.message(error)
            )

            raise Refused, message: "sign-in failed, try again shortly", plug_status: 503
          else
            raise Refused, message: "your account has no access to this app", plug_status: 403
          end
      end
    end

    defp expire(socket, %Identity{exp: exp}, config) when is_integer(exp) do
      delay = max(exp * 1000 - System.os_time(:millisecond), 0)
      Process.send_after(self(), {__MODULE__, :expired}, delay)
      grace = config.grace

      socket
      |> LiveView.attach_hook(__MODULE__, :handle_info, &handle_info(&1, &2, grace))
      |> track_path()
    end

    defp expire(socket, _identity, _config), do: socket

    # The path to come back to after a reload; only a LiveView of the router has one.
    defp track_path(%{router: nil} = socket), do: socket

    defp track_path(socket) do
      LiveView.attach_hook(socket, __MODULE__, :handle_params, fn _params, uri, socket ->
        %URI{path: path, query: query} = URI.parse(uri)
        path = if query in [nil, ""], do: path, else: path <> "?" <> query
        {:cont, LiveView.put_private(socket, :agentspaces_path, path)}
      end)
    end

    @doc false
    # Whether this LiveView process's identity has expired: its components
    # (`AshAuthentication.AgentSpaces.LiveComponent`) run in it and ask.
    def expired?, do: Process.get({__MODULE__, :expired}, false)

    # Past exp the identity is spent: the page's own events stop here, and those of its
    # components that use AshAuthentication.AgentSpaces.LiveComponent, whether or not its
    # script reconnects, until the reload `grace` later.
    defp handle_info({__MODULE__, :expired}, socket, grace) do
      Process.send_after(self(), {__MODULE__, :reload}, grace)
      Process.put({__MODULE__, :expired}, true)

      {:halt,
       socket
       |> LiveView.attach_hook(__MODULE__, :handle_event, fn _event, _params, socket ->
         {:halt, socket}
       end)
       |> LiveView.push_event("agentspaces:expired", %{refresh: Paths.refresh()})}
    end

    defp handle_info({__MODULE__, :reload}, socket, _grace) do
      {:halt, LiveView.redirect(socket, to: Paths.sign_in(socket.private[:agentspaces_path]))}
    end

    defp handle_info(_message, socket, _grace), do: {:cont, socket}
  end
end
