defmodule AshAuthentication.AgentSpaces.TestUser do
  @moduledoc false
  # Anyone the portal signed in gets a user; an existing user without a sub is linked by email.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.TestDomain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

  authentication do
    subject_name :user

    strategies do
      agentspaces do
        register :always
        link_by_email? true
      end
    end
  end

  postgres do
    table "users"
    repo AshAuthentication.AgentSpaces.TestRepo
  end

  actions do
    defaults [:read, :destroy, create: [:email, :name]]
  end

  attributes do
    uuid_primary_key :id
    attribute :portal_sub, :string, public?: true
    attribute :email, :ci_string, public?: true
    attribute :name, :string, public?: true
    attribute :locale, :string, public?: true
  end

  identities do
    identity :unique_portal_sub, [:portal_sub]
    identity :unique_email, [:email]
  end
end
