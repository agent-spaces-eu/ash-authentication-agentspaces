defmodule AshAuthentication.AgentSpaces do
  @moduledoc """
  The identity of an AgentSpaces web portal as the user and Ash actor of an app behind it.

  A web portal's edge signs people in (password, magic link, Google, Microsoft,
  AgentSpaces) and passes the result on to the app in the `x-agentspaces-identity`
  header. This package makes that identity the app's user:

    * `AshAuthentication.Strategy.AgentSpaces`, the strategy on the user resource: users
      keyed on the portal's `sub`, their email, name and locale filled in;
    * `AshAuthentication.AgentSpaces.Plug`, in a router pipeline: `current_user` and the
      Ash actor from the header;
    * `AshAuthentication.AgentSpaces.LiveSession`, the LiveView `on_mount` hook: the user
      from the socket's own upgrade, until the identity expires;
    * `AshAuthentication.AgentSpaces.SignupPlug`, the sign-up approval call, answered by
      the resource's `approve_signup` action (`AshAuthentication.AgentSpaces.Approval`);
    * `AshAuthentication.AgentSpaces.Checks.Kind` and `.Scope`, policy checks;
    * `AshAuthentication.AgentSpaces.Paths` and `.Components`, the portal's own paths and
      the sign-out form;
    * `AshAuthentication.AgentSpaces.Identity`, the decoded header;
    * `AshAuthentication.AgentSpaces.Test`, requests as the edge passes them on, for tests;
    * `AshAuthentication.AgentSpaces.DevEdge`, a stand-in for the edge in development.
  """

  require Logger

  alias AshAuthentication.AgentSpaces.Identity

  @doc """
  Signs in the user of an identity through the resource's `agentspaces` strategy, as the
  plug does. Options: `:strategy` (its name, when there is more than one), and `:tenant`
  and `:context` for the action.
  """
  @spec sign_in(Ash.Resource.t(), Identity.t(), keyword) ::
          {:ok, Ash.Resource.Record.t()} | {:error, Exception.t()}
  def sign_in(resource, %Identity{} = identity, opts \\ []) do
    {name, opts} = Keyword.pop(opts, :strategy)

    resource
    |> strategy!(name)
    |> AshAuthentication.Strategy.action(:sign_in, %{identity: identity}, opts)
  end

  @doc """
  Answers a sign-up approval call, as `AshAuthentication.AgentSpaces.SignupPlug` does:
  `body` is the call's JSON body (`sub`, `email`, `via`, `locale`, `invite`,
  `signup_link`). The resource's `approve_signup` action decides; an approved sign-up's
  user is recorded, with its data. Options as for `sign_in/3`.
  """
  @spec approve_signup(Ash.Resource.t(), map, keyword) ::
          {:ok, AshAuthentication.AgentSpaces.Approval.t()} | {:error, Exception.t()}
  def approve_signup(resource, body, opts \\ []) do
    {name, opts} = Keyword.pop(opts, :strategy)

    resource
    |> strategy!(name)
    |> AshAuthentication.Strategy.action(:approve_signup, body, opts)
  end

  @doc false
  def strategy!(resource, nil) do
    resource
    |> AshAuthentication.Info.authentication_strategies()
    |> Enum.find(&match?(%AshAuthentication.Strategy.AgentSpaces{}, &1)) ||
      raise ArgumentError, "No agentspaces strategy on #{inspect(resource)}"
  end

  def strategy!(resource, name), do: AshAuthentication.Info.strategy!(resource, name)

  @doc "The identity a user was signed in with, from its metadata, or `nil`."
  @spec identity(Ash.Resource.Record.t() | nil) :: Identity.t() | nil
  def identity(nil), do: nil
  def identity(%{__metadata__: metadata}), do: Map.get(metadata, :agentspaces_identity)

  @doc """
  Warns when a Phoenix endpoint listens on anything but loopback (`127.0.0.1`, `::1`):
  the identity header can be trusted only because the edge is the only way into the
  service. Call it at boot, after the endpoint in the application's children:

  ```elixir
  {:ok, pid} = Supervisor.start_link(children, opts)
  AshAuthentication.AgentSpaces.warn_unless_loopback(MyAppWeb.Endpoint)
  {:ok, pid}
  ```

  Returns `:ok`, or `{:exposed, addresses}` after the warning. An endpoint that runs no
  server (`server: false`) listens nowhere.
  """
  @spec warn_unless_loopback(module) :: :ok | {:exposed, [{atom, term}]}
  def warn_unless_loopback(endpoint) do
    case exposed(endpoint) do
      [] ->
        :ok

      exposed ->
        Logger.warning(
          "AshAuthentication.AgentSpaces: #{inspect(endpoint)} listens on " <>
            Enum.map_join(exposed, ", ", fn {scheme, ip} -> "#{scheme} #{inspect(ip)}" end) <>
            ": anything that reaches it can send an identity header. Listen on " <>
            "127.0.0.1 only (http: [ip: {127, 0, 0, 1}]), so that the portal's edge is the only way in."
        )

        {:exposed, exposed}
    end
  end

  @doc false
  # The endpoint's listeners that are not loopback-only.
  def exposed(endpoint) do
    if server?(endpoint) do
      for scheme <- [:http, :https],
          config = endpoint.config(scheme),
          is_list(config),
          ip = Keyword.get(config, :ip, :any),
          not loopback?(ip),
          do: {scheme, ip}
    else
      []
    end
  end

  # Only a Phoenix endpoint has a server to start.
  defp server?(endpoint) do
    Code.ensure_loaded?(Phoenix.Endpoint) and
      Phoenix.Endpoint.server?(endpoint.config(:otp_app), endpoint)
  end

  @doc false
  def loopback?({127, _, _, _}), do: true
  def loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  def loopback?(:loopback), do: true
  def loopback?({:local, _path}), do: true
  def loopback?(_ip), do: false
end
