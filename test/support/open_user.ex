defmodule AshAuthentication.AgentSpaces.OpenUser do
  @moduledoc false
  # Anyone gets a user, no linking by email, a unique email; attributes named explicitly.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.TestDomain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

  authentication do
    strategies do
      agentspaces :portal do
        sub_attribute :sub
        email_attribute :mail
        name_attribute false
        identity :by_sub
        register :always
      end
    end
  end

  postgres do
    table "open_users"
    repo AshAuthentication.AgentSpaces.TestRepo
  end

  actions do
    defaults [:read]
  end

  attributes do
    uuid_primary_key :id
    attribute :sub, :string, allow_nil?: false, public?: true
    attribute :mail, :string, public?: true
    attribute :name, :string, public?: true
  end

  identities do
    identity :by_sub, [:sub]
    identity :unique_mail, [:mail]
  end
end
