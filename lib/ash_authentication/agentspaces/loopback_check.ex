defmodule AshAuthentication.AgentSpaces.LoopbackCheck do
  @moduledoc """
  Runs `AshAuthentication.AgentSpaces.warn_unless_loopback/1` once at boot, as a child of
  the application's supervisor after the endpoint (the installer adds it):

  ```elixir
  children = [
    # ...
    MyAppWeb.Endpoint,
    {AshAuthentication.AgentSpaces.LoopbackCheck, MyAppWeb.Endpoint}
  ]
  ```

  It warns and exits at once (a temporary child): it never stops the application.
  """

  @doc false
  def child_spec(endpoint) when is_atom(endpoint) do
    %{
      id: {__MODULE__, endpoint},
      start:
        {Task, :start_link, [AshAuthentication.AgentSpaces, :warn_unless_loopback, [endpoint]]},
      restart: :temporary
    }
  end
end
