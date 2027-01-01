if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule AshAuthentication.AgentSpaces.LiveComponent do
    @moduledoc """
    Stops a stateful LiveComponent's own events once its LiveView's identity has expired.

    `AshAuthentication.AgentSpaces.LiveSession` stops the LiveView's events at `exp`, but
    an event sent to a component (`phx-target={@myself}`) goes to the component's
    `handle_event/3`, past the LiveView's hooks. A component that `use`s this module
    ignores its events from `exp` on, like its LiveView:

    ```elixir
    # the web module
    def live_component do
      quote do
        use Phoenix.LiveComponent
        use AshAuthentication.AgentSpaces.LiveComponent
        ...
      end
    end
    ```

    `mix ash_authentication_agentspaces.install` adds it there. A component whose module
    doesn't `use` it keeps taking events until the page reconnects or reloads (at most
    the live session's `:grace` after `exp`).
    """

    @doc false
    defmacro __using__(_opts) do
      quote do
        @before_compile AshAuthentication.AgentSpaces.LiveComponent
      end
    end

    @doc false
    defmacro __before_compile__(env) do
      if Module.defines?(env.module, {:handle_event, 3}, :def) do
        quote do
          defoverridable handle_event: 3

          def handle_event(event, params, socket) do
            if AshAuthentication.AgentSpaces.LiveSession.expired?(),
              do: {:noreply, socket},
              else: super(event, params, socket)
          end
        end
      end
    end
  end
end
