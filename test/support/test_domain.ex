defmodule AshAuthentication.AgentSpaces.TestDomain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource AshAuthentication.AgentSpaces.TestUser
    resource AshAuthentication.AgentSpaces.ApprovedUser
    resource AshAuthentication.AgentSpaces.OpenUser
    resource AshAuthentication.AgentSpaces.LooseUser
    resource AshAuthentication.AgentSpaces.TeamUser
    resource AshAuthentication.AgentSpaces.NoStrategyUser
  end
end

defmodule AshAuthentication.AgentSpaces.OpenDomain do
  @moduledoc false
  # For resources compiled in a test, which no domain can list.
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end
