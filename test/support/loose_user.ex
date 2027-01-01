defmodule AshAuthentication.AgentSpaces.LooseUser do
  @moduledoc false
  # Links by email, but its emails aren't unique and take 40 characters at most; its locale
  # takes two letters only.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.TestDomain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

  authentication do
    strategies do
      agentspaces do
        register :always
        link_by_email? true
      end
    end
  end

  postgres do
    table "loose_users"
    repo AshAuthentication.AgentSpaces.TestRepo
  end

  actions do
    defaults [:read, create: [:email]]
  end

  attributes do
    uuid_primary_key :id
    attribute :portal_sub, :string, public?: true
    attribute :email, :string, public?: true, constraints: [max_length: 40]
    attribute :locale, :string, public?: true, constraints: [max_length: 2]
  end

  identities do
    identity :unique_portal_sub, [:portal_sub]
  end
end
