defmodule AshAuthentication.AgentSpaces.TestWeb.Counter do
  @moduledoc false
  # A stateful component with its own events (phx-target={@myself}).
  use Phoenix.LiveComponent
  use AshAuthentication.AgentSpaces.LiveComponent

  @impl true
  def mount(socket), do: {:ok, assign(socket, :count, 0)}

  @impl true
  def handle_event("count", _params, socket), do: {:noreply, update(socket, :count, &(&1 + 1))}

  @impl true
  def render(assigns) do
    ~H"""
    <p id={@id} phx-click="count" phx-target={@myself}>{@count}</p>
    """
  end
end

defmodule AshAuthentication.AgentSpaces.TestWeb.Whoami do
  @moduledoc false
  use Phoenix.LiveView

  @impl true
  def mount(_params, _session, socket), do: {:ok, Phoenix.Component.assign(socket, :work, 0)}

  @impl true
  def handle_event("work", _params, socket),
    do: {:noreply, Phoenix.Component.update(socket, :work, &(&1 + 1))}

  @impl true
  def render(assigns) do
    ~H"""
    <p id="work">{@work}</p>
    <.live_component module={AshAuthentication.AgentSpaces.TestWeb.Counter} id="count" />
    <p id="user">{if @current_user, do: @current_user.portal_sub, else: "anonymous"}</p>
    <p id="kind">{if @agentspaces_identity, do: @agentspaces_identity.kind}</p>
    """
  end
end

defmodule AshAuthentication.AgentSpaces.TestWeb.Isolated do
  @moduledoc false
  # Mounted outside the router (live_isolated, live_render): it knows no path.
  use Phoenix.LiveView

  on_mount(
    {AshAuthentication.AgentSpaces.LiveSession,
     resource: AshAuthentication.AgentSpaces.TestUser, grace: 10}
  )

  @impl true
  def mount(_params, _session, socket), do: {:ok, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <p id="user">{@current_user.portal_sub}</p>
    """
  end
end

defmodule AshAuthentication.AgentSpaces.TestWeb.Router do
  @moduledoc false
  use Phoenix.Router
  import Phoenix.LiveView.Router

  alias AshAuthentication.AgentSpaces.{
    ApprovedUser,
    LiveSession,
    SignupPlug,
    TestUser,
    TestWeb,
    UnreachableUser
  }

  pipeline :browser do
    plug(:fetch_session)
    plug(AshAuthentication.AgentSpaces.Plug, resource: TestUser)
  end

  pipeline :open_browser do
    plug(:fetch_session)
    plug(AshAuthentication.AgentSpaces.Plug, resource: TestUser, allow_anonymous?: true)
  end

  pipeline :bare do
    plug(:fetch_session)
  end

  scope "/" do
    pipe_through :browser

    live_session :signed_in, on_mount: [{LiveSession, resource: TestUser}] do
      live("/", TestWeb.Whoami)
    end
  end

  # The pipeline takes more than the live session: anonymous visitors, every kind.
  scope "/open" do
    pipe_through :open_browser

    live_session :open_signed_in, on_mount: [{LiveSession, resource: TestUser}] do
      live("/", TestWeb.Whoami)
    end

    live_session :open_anonymous,
      on_mount: [{LiveSession, resource: TestUser, allow_anonymous?: true}] do
      live("/anonymous", TestWeb.Whoami)
    end
  end

  scope "/bare" do
    pipe_through :bare

    live_session :bare, on_mount: [{LiveSession, resource: TestUser}] do
      live("/", TestWeb.Whoami)
    end

    live_session :anonymous,
      on_mount: [{LiveSession, resource: TestUser, allow_anonymous?: true}] do
      live("/anonymous", TestWeb.Whoami)
    end

    live_session :oauth, on_mount: [{LiveSession, resource: TestUser, kinds: [:oauth]}] do
      live("/oauth", TestWeb.Whoami)
    end

    live_session :approved,
      on_mount: [{LiveSession, resource: ApprovedUser, assign: :current_user}] do
      live("/approved", TestWeb.Whoami)
    end

    live_session :unreachable,
      on_mount: [{LiveSession, resource: UnreachableUser, assign: :current_user}] do
      live("/unreachable", TestWeb.Whoami)
    end

    live_session :long_grace, on_mount: [{LiveSession, resource: TestUser, grace: 60_000}] do
      live("/long-grace", TestWeb.Whoami)
    end

    live_session :short, on_mount: [{LiveSession, resource: TestUser, grace: 50}] do
      live("/short", TestWeb.Whoami)
    end
  end

  forward(SignupPlug.path(), SignupPlug, resource: ApprovedUser)
end

defmodule AshAuthentication.AgentSpaces.TestWeb.Endpoint do
  @moduledoc false
  use Phoenix.Endpoint, otp_app: :ash_authentication_agentspaces

  @session_options [store: :cookie, key: "_test", signing_salt: "test-salt"]

  socket("/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [:x_headers, session: @session_options]]
  )

  plug(Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: Jason)
  plug(Plug.Session, @session_options)
  plug(AshAuthentication.AgentSpaces.TestWeb.Router)
end

defmodule AshAuthentication.AgentSpaces.TestWeb.Errors do
  @moduledoc false
  def render(template, _assigns), do: template
end
