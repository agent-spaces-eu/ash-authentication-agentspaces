defmodule AshAuthentication.AgentSpaces.Plug do
  @moduledoc """
  Signs the request's user in from the identity header, in a router pipeline.

  ```elixir
  pipeline :browser do
    # ...
    plug AshAuthentication.AgentSpaces.Plug, resource: MyApp.Accounts.User
  end

  pipeline :mcp do
    plug AshAuthentication.AgentSpaces.Plug,
      resource: MyApp.Accounts.User,
      kinds: [:oauth],
      on_missing: :unauthorized
  end
  ```

  It decodes `x-agentspaces-identity`, runs the strategy's sign-in action, and sets the
  user as `conn.assigns.current_user` (after the resource's subject name) and as the Ash
  actor (`Ash.PlugHelpers.set_actor/2`). The decoded identity is
  `conn.assigns.agentspaces_identity` and the user's `agentspaces_identity` metadata.

  A request whose kind is `service` is always refused: only the sign-up approval call
  makes it, and it has its own plug.

  ## Options

    * `:resource` - the user resource (required).
    * `:strategy` - the strategy's name, when the resource has more than one of this kind.
    * `:kinds` - the kinds this pipeline takes. Default: `[:session, :oauth, :developer]`.
    * `:scopes` - the scopes an `:oauth` request must carry, all of them (`["mcp"]` for an
      MCP endpoint). Other kinds carry no OAuth scope and are not checked: restrict them
      with `:kinds`. Default `[]`.
    * `:on_missing` - a request without a valid header: `:redirect` (the default) sends a
      browser to the portal's sign-in, which comes back to the same path; `:unauthorized`
      answers `401`, for API pipelines.
    * `:allow_anonymous?` - for a portal with anonymous access: a request without the
      header passes with `current_user` set to `nil` and no actor. Default `false`.
    * `:assign` - the assign for the user. Default `:current_<subject name>`.
    * `:on_error` - `fun(conn, reason)` for a refused request instead of the default
      answers; `reason` is `:missing`, `{:invalid, error}`, `{:kind, kind}` or
      `{:scope, missing}` or `{:sign_in, error}`. It must halt the conn.

  Without the header the request did not come through the edge signed in: on a portal
  that requires sign-in that cannot happen, so it came from inside the machine.
  """

  @behaviour Plug

  require Logger

  alias AshAuthentication.{AgentSpaces, AgentSpaces.Identity, Info}
  alias Plug.Conn

  @default_kinds [:session, :oauth, :developer]

  @impl true
  # sobelow_skip ["DOS.BinToAtom"]
  def init(opts) do
    resource = Keyword.fetch!(opts, :resource)
    kinds = Keyword.get(opts, :kinds, @default_kinds)

    if :service in kinds do
      raise ArgumentError,
            "#{inspect(__MODULE__)} never takes kind :service: use the sign-up approval plug"
    end

    case kinds -- Identity.kinds() do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown kinds: #{inspect(unknown)}"
    end

    on_missing = Keyword.get(opts, :on_missing, :redirect)

    unless on_missing in [:redirect, :unauthorized] do
      raise ArgumentError,
            "on_missing must be :redirect or :unauthorized, got: #{inspect(on_missing)}"
    end

    %{
      resource: resource,
      strategy: Keyword.get(opts, :strategy),
      kinds: kinds,
      scopes: Keyword.get(opts, :scopes, []),
      on_missing: on_missing,
      allow_anonymous?: Keyword.get(opts, :allow_anonymous?, false),
      assign:
        Keyword.get_lazy(opts, :assign, fn ->
          :"current_#{Info.authentication_subject_name!(resource)}"
        end),
      on_error: Keyword.get(opts, :on_error)
    }
  end

  @impl true
  def call(conn, config) do
    case Identity.from_headers(conn) do
      {:ok, identity} ->
        sign_in(conn, identity, config)

      {:error, :missing} ->
        missing(conn, config)

      {:error, error} ->
        log_invalid(error)
        refuse(conn, {:invalid, error}, config)
    end
  end

  defp sign_in(conn, identity, config) do
    cond do
      identity.kind not in config.kinds ->
        refuse(conn, {:kind, identity.kind}, config)

      (missing = missing_scopes(identity, config)) != [] ->
        refuse(conn, {:scope, missing}, config)

      true ->
        do_sign_in(conn, identity, config)
    end
  end

  defp missing_scopes(%{kind: :oauth, scope: scope}, config), do: config.scopes -- scope
  defp missing_scopes(_identity, _config), do: []

  defp do_sign_in(conn, identity, config) do
    case AgentSpaces.sign_in(config.resource, identity,
           strategy: config.strategy,
           tenant: Ash.PlugHelpers.get_tenant(conn),
           context: Ash.PlugHelpers.get_context(conn) || %{}
         ) do
      {:ok, user} ->
        conn
        |> Ash.PlugHelpers.set_actor(user)
        |> Conn.assign(config.assign, user)
        |> Conn.assign(:agentspaces_identity, identity)

      {:error, error} ->
        refuse(conn, {:sign_in, error}, config)
    end
  end

  defp missing(conn, %{allow_anonymous?: true} = config) do
    conn
    |> Conn.assign(config.assign, nil)
    |> Conn.assign(:agentspaces_identity, nil)
  end

  defp missing(conn, config), do: refuse(conn, :missing, config)

  defp refuse(conn, reason, %{on_error: on_error}) when is_function(on_error, 2),
    do: on_error.(conn, reason)

  # A header this package can't read (another version) is refused like no header.
  defp refuse(conn, :missing, config), do: no_identity(conn, config)
  defp refuse(conn, {:invalid, _error}, config), do: no_identity(conn, config)

  defp refuse(conn, {:kind, kind}, _config),
    do: send(conn, 403, "#{kind} requests are not accepted here\n")

  defp refuse(conn, {:scope, missing}, _config),
    do: send(conn, 403, "this needs the scope #{Enum.join(missing, " ")}\n")

  defp refuse(conn, {:sign_in, error}, _config) do
    if retry?(error) do
      Logger.error("AshAuthentication.AgentSpaces: sign-in failed: " <> Exception.message(error))
      send(conn, 503, "try again shortly\n")
    else
      Logger.info("AshAuthentication.AgentSpaces: sign-in refused: " <> Exception.message(error))
      send(conn, 403, "your account has no access to this app\n")
    end
  end

  defp no_identity(conn, config) do
    if config.allow_anonymous? do
      missing(conn, config)
    else
      case config.on_missing do
        :redirect -> redirect_to_sign_in(conn)
        :unauthorized -> send(conn, 401, "sign-in required\n")
      end
    end
  end

  # A refusal (no user, a relink, an invalid write) is the answer; anything else (the
  # database down, a bug) may pass, so the browser should try again.
  @doc false
  def retry?(%{caused_by: %{__exception__: true, class: class}}),
    do: class in [:unknown, :framework]

  def retry?(_error), do: false

  @doc false
  def sign_in_path(conn) do
    path =
      if conn.query_string == "",
        do: conn.request_path,
        else: conn.request_path <> "?" <> conn.query_string

    AshAuthentication.AgentSpaces.Paths.sign_in(path)
  end

  defp redirect_to_sign_in(conn) do
    location = sign_in_path(conn)

    conn
    |> Conn.put_resp_header("location", location)
    |> send(302, "")
  end

  defp send(conn, status, body) do
    conn
    |> Conn.put_resp_content_type("text/plain")
    |> Conn.send_resp(status, body)
    |> Conn.halt()
  end

  # Once per version or reason: every request of a portal that speaks a newer protocol
  # would otherwise log the same line.
  defp log_invalid(error) do
    key = {__MODULE__, :logged, if(is_tuple(error), do: elem(error, 0), else: error)}

    unless :persistent_term.get(key, false) do
      :persistent_term.put(key, true)

      Logger.warning(
        "AshAuthentication.AgentSpaces: refused the identity header: #{inspect(error)}"
      )
    end
  end
end
