defmodule AshAuthentication.AgentSpaces.NoStrategyUser do
  @moduledoc false
  # ash_authentication without the agentspaces strategy.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.TestDomain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshAuthentication]

  actions do
    defaults [:read]
  end

  attributes do
    uuid_primary_key :id
  end
end
