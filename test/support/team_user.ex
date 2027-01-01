defmodule AshAuthentication.AgentSpaces.TeamUser do
  @moduledoc false
  # Its actions need the caller's shared context to name the team, as an app's actions can
  # need the request's data.
  use Ash.Resource,
    domain: AshAuthentication.AgentSpaces.TestDomain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces],
    # The strategy reads through the primary read: that is where the check must be.
    primary_read_warning?: false

  authentication do
    strategies do
      agentspaces do
        register :always
        name_attribute false
        locale_attribute false
      end
    end
  end

  postgres do
    table "team_users"
    repo AshAuthentication.AgentSpaces.TestRepo
  end

  actions do
    read :read do
      primary? true

      prepare fn query, _context ->
        if query.context[:shared][:team],
          do: query,
          else: Ash.Query.add_error(query, "no team in the shared context")
      end
    end
  end

  changes do
    change AshAuthentication.AgentSpaces.TeamUser.SetTeam
  end

  attributes do
    uuid_primary_key :id
    attribute :portal_sub, :string, public?: true
    attribute :email, :string, public?: true
    attribute :team, :string, public?: true
  end

  identities do
    identity :unique_portal_sub, [:portal_sub]
  end
end

defmodule AshAuthentication.AgentSpaces.TeamUser.SetTeam do
  @moduledoc false
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context[:shared][:team] do
      nil -> Ash.Changeset.add_error(changeset, "no team in the shared context")
      team -> Ash.Changeset.force_change_attribute(changeset, :team, team)
    end
  end

  @impl true
  def atomic(changeset, _opts, _context) do
    case changeset.context[:shared][:team] do
      nil -> {:error, "no team in the shared context"}
      team -> {:atomic, %{team: team}}
    end
  end
end
