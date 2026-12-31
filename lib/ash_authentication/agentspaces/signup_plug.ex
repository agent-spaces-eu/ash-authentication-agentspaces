defmodule AshAuthentication.AgentSpaces.SignupPlug do
  @moduledoc """
  Answers the web portal's sign-up approval call,
  `POST /.well-known/agentspaces/web-portal/v1/signup`
  ([Sign-ups and approval](https://docs.agent-spaces.eu/building-blocks/web-portals/signup/)).

  ```elixir
  # in the router, outside any pipeline that requires a signed-in user
  forward AshAuthentication.AgentSpaces.SignupPlug.path(),
          AshAuthentication.AgentSpaces.SignupPlug,
          resource: MyApp.Accounts.User
  ```

  The auth service makes the call itself, as `kind: "service"`: any other identity, or
  none, is refused (`403`, `401`), so a signed-in user can't approve themselves. The user
  resource's `approve_signup` action decides (`AshAuthentication.AgentSpaces.Approval`;
  the strategy's default approves members signing in with AgentSpaces, and invites and
  sign-up links of the app); an approved sign-up's user is recorded at once, keyed on its
  `sub`, with its email and locale, and the invite's or sign-up link's `data` for the
  strategy's `signup_data_attributes`. The call is idempotent on `sub`.

  A failing database answers `503`, which the auth service takes as a refusal; the person
  can try again with the same link.

  ## Options

    * `:resource` - the user resource (required).
    * `:strategy` - the strategy's name, when the resource has more than one of its kind.
  """

  @behaviour Plug

  require Logger

  alias AshAuthentication.AgentSpaces
  alias AshAuthentication.AgentSpaces.{Approval, Identity}
  alias Plug.Conn

  @path "/.well-known/agentspaces/web-portal/v1/signup"
  @max_body 64_000

  @doc "The path the auth service calls, `#{@path}`."
  @spec path() :: String.t()
  def path, do: @path

  @impl true
  def init(opts) do
    %{resource: Keyword.fetch!(opts, :resource), strategy: Keyword.get(opts, :strategy)}
  end

  @impl true
  def call(%Conn{method: "POST"} = conn, config) do
    with {:ok, %Identity{kind: :service}} <- Identity.from_headers(conn),
         {:ok, conn, body} <- body(conn),
         :ok <- version(body),
         :ok <- sub(body) do
      approve(conn, body, config)
    else
      {:ok, %Identity{kind: kind}} ->
        send(conn, 403, %{error: "only the auth service may call this, not kind #{kind}"})

      {:error, :missing} ->
        send(conn, 401, %{error: "the auth service's identity is required"})

      {:error, {:body, reason}} ->
        send(conn, 400, %{error: reason})

      {:error, _invalid} ->
        send(conn, 401, %{error: "the identity header is not valid"})
    end
  end

  def call(conn, _config) do
    conn
    |> Conn.put_resp_header("allow", "POST")
    |> send(405, %{error: "POST only"})
  end

  defp approve(conn, body, config) do
    case AgentSpaces.approve_signup(config.resource, body,
           strategy: config.strategy,
           tenant: Ash.PlugHelpers.get_tenant(conn),
           context: Ash.PlugHelpers.get_context(conn) || %{}
         ) do
      {:ok, %Approval{} = approval} ->
        send(conn, 200, Approval.to_json(approval))

      {:error, error} ->
        Logger.error(
          "AshAuthentication.AgentSpaces: the sign-up approval of #{inspect(body["sub"])} failed: " <>
            Exception.message(error)
        )

        send(conn, 503, %{error: "try again shortly"})
    end
  end

  # Plug.Parsers has read a JSON body already in a Phoenix endpoint; without it, read it.
  defp body(%Conn{body_params: params} = conn)
       when not is_struct(params) and map_size(params) > 0,
       do: {:ok, conn, params}

  defp body(conn) do
    case Conn.read_body(conn, length: @max_body) do
      {:ok, raw, conn} -> decode(conn, raw)
      _more_or_error -> {:error, {:body, "the body could not be read (at most 64 kB)"}}
    end
  end

  defp decode(conn, raw) do
    case Jason.decode(raw) do
      {:ok, %{} = body} -> {:ok, conn, body}
      _ -> {:error, {:body, "the body must be a JSON object"}}
    end
  end

  defp version(%{"v" => 1}), do: :ok
  defp version(%{"v" => v}), do: {:error, {:body, "unknown version #{inspect(v)}"}}
  defp version(_body), do: {:error, {:body, "the body has no version"}}

  defp sub(%{"sub" => sub}) when is_binary(sub) and sub != "", do: :ok
  defp sub(_body), do: {:error, {:body, "the body has no sub"}}

  defp send(conn, status, body) do
    conn
    |> Conn.put_resp_content_type("application/json")
    |> Conn.send_resp(status, Jason.encode!(body))
    |> Conn.halt()
  end
end
