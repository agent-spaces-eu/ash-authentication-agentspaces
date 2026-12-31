defmodule AshAuthentication.AgentSpaces.TestRepo do
  @moduledoc false
  use AshPostgres.Repo, otp_app: :ash_authentication_agentspaces

  def installed_extensions, do: ["ash-functions", "citext"]
  def min_pg_version, do: %Version{major: 16, minor: 0, patch: 0}
end
