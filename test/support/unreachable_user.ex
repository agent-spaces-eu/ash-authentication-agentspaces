defmodule AshAuthentication.AgentSpaces.UnreachableUser do
  @moduledoc false
  # Its table doesn't exist: every query fails, as with a database that is down.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.OpenDomain,
    validate_domain_inclusion?: false,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

  authentication do
    strategies do
      agentspaces do
        register :always
      end
    end
  end

  postgres do
    table "no_such_table"
    repo AshAuthentication.AgentSpaces.TestRepo
  end

  actions do
    defaults [:read]
  end

  attributes do
    uuid_primary_key :id
    attribute :portal_sub, :string, public?: true
  end

  identities do
    identity :unique_portal_sub, [:portal_sub]
  end
end
