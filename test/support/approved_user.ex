defmodule AshAuthentication.AgentSpaces.ApprovedUser do
  @moduledoc false
  # The defaults: only users that exist sign in, no linking by email, no locale attribute.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.TestDomain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

  authentication do
    strategies do
      agentspaces do
        signup_data_attributes([:role])
      end
    end
  end

  postgres do
    table "approved_users"
    repo AshAuthentication.AgentSpaces.TestRepo
  end

  actions do
    defaults [:read, create: [:portal_sub, :email]]
  end

  attributes do
    uuid_primary_key :id
    attribute :portal_sub, :string, allow_nil?: false, public?: true
    attribute :email, :string, public?: true
    attribute :name, :string, public?: true
    attribute :role, :string, public?: true
  end

  identities do
    identity :unique_portal_sub, [:portal_sub]
  end
end
