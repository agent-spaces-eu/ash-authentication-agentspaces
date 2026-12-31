defmodule AshAuthentication.AgentSpaces.DevEdge do
  @moduledoc """
  A stand-in for the portal's edge on a laptop: it removes any `x-agentspaces-*` header a
  request brings and passes on a configured identity instead, so the app runs signed in
  without a portal. For development only.

  ```elixir
  # config/dev.exs
  config :ash_authentication_agentspaces, AshAuthentication.AgentSpaces.DevEdge,
    identity: [sub: "dev-user", email: "dev@example.com", name: "Dev"]

  # the endpoint, before the router
  if code_reloading? do
    plug AshAuthentication.AgentSpaces.DevEdge
  end
  ```

  The identity takes the fields of `AshAuthentication.AgentSpaces.Test.identity/1`, without
  an `exp` unless given; `identity: nil` passes requests on as an anonymous visitor's. The
  LiveView hook takes the same identity on the socket's connect (the endpoint's plugs
  don't see a socket's upgrade), and only while it is configured.

  It refuses to run inside a release (`RELEASE_NAME` set), when the endpoint listens on
  anything but loopback, and for a request from anywhere but loopback (`403`).
  """

  @behaviour Plug

  alias AshAuthentication.AgentSpaces
  alias AshAuthentication.AgentSpaces.{Identity, Test}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    check!(conn.private[:phoenix_endpoint])

    if AgentSpaces.loopback?(conn.remote_ip) do
      conn = %{conn | req_headers: Enum.reject(conn.req_headers, &agentspaces_header?/1)}

      case identity() do
        nil -> conn
        identity -> Plug.Conn.put_req_header(conn, Identity.header(), Identity.encode(identity))
      end
    else
      conn
      |> Plug.Conn.put_resp_content_type("text/plain")
      |> Plug.Conn.send_resp(403, "the development stand-in for the edge takes loopback only\n")
      |> Plug.Conn.halt()
    end
  end

  @doc false
  # The identity for a LiveView socket's connect, while the stand-in is configured.
  def live_identity(endpoint) do
    if configured?() do
      check!(endpoint)
      identity()
    end
  end

  defp configured? do
    :ash_authentication_agentspaces
    |> Application.get_env(__MODULE__, [])
    |> Keyword.has_key?(:identity)
  end

  defp identity do
    case Application.get_env(:ash_authentication_agentspaces, __MODULE__, [])[:identity] do
      nil -> nil
      fields -> fields |> Map.new() |> Map.put_new(:exp, nil) |> Test.identity()
    end
  end

  defp agentspaces_header?({name, _value}), do: String.starts_with?(name, "x-agentspaces-")

  defp check!(endpoint) do
    if System.get_env("RELEASE_NAME") do
      raise "#{inspect(__MODULE__)} is for development only, and refuses to run in a release"
    end

    if endpoint do
      case AgentSpaces.exposed(endpoint) do
        [] ->
          :ok

        exposed ->
          raise "#{inspect(__MODULE__)} refuses to run: #{inspect(endpoint)} listens on " <>
                  "#{inspect(exposed)}, not on loopback only"
      end
    end

    :ok
  end
end
