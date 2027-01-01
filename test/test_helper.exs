alias AshAuthentication.AgentSpaces.TestRepo

# The test resources' tables, made fresh each run (no migrations to keep for a test schema).
_ = TestRepo.__adapter__().storage_up(TestRepo.config())
{:ok, _} = TestRepo.start_link()

# ash_postgres's SQL functions, as its migration generator installs them in an app.
[{migration, _}] =
  Code.compile_string("""
  defmodule AshAuthentication.AgentSpaces.TestRepo.AshFunctions do
    use Ecto.Migration
    def up do
      #{AshPostgres.MigrationGenerator.AshFunctions.install(nil)}
    end
  end
  """)

Ecto.Migrator.run(TestRepo, [{1, migration}], :up, all: true, log: false)

# The unique indexes carry the names ash_postgres's migrations give an identity, so a
# conflict is the Ash error an app sees.
for sql <- [
      "CREATE EXTENSION IF NOT EXISTS citext",
      "DROP TABLE IF EXISTS users, approved_users, open_users, loose_users, team_users",
      "CREATE TABLE users (id uuid PRIMARY KEY, portal_sub text, email citext, name text, locale text)",
      "CREATE UNIQUE INDEX users_unique_portal_sub_index ON users (portal_sub)",
      "CREATE UNIQUE INDEX users_unique_email_index ON users (email)",
      """
      CREATE TABLE approved_users (
        id uuid PRIMARY KEY, portal_sub text NOT NULL, email text, name text, role text, via text
      )
      """,
      "CREATE UNIQUE INDEX approved_users_unique_portal_sub_index ON approved_users (portal_sub)",
      "CREATE TABLE loose_users (id uuid PRIMARY KEY, portal_sub text, email text, locale text)",
      "CREATE UNIQUE INDEX loose_users_unique_portal_sub_index ON loose_users (portal_sub)",
      "CREATE TABLE team_users (id uuid PRIMARY KEY, portal_sub text, email text, team text)",
      "CREATE UNIQUE INDEX team_users_unique_portal_sub_index ON team_users (portal_sub)",
      "CREATE TABLE open_users (id uuid PRIMARY KEY, sub text NOT NULL, mail text, name text)",
      "CREATE UNIQUE INDEX open_users_by_sub_index ON open_users (sub)",
      "CREATE UNIQUE INDEX open_users_unique_mail_index ON open_users (mail)"
    ] do
  Ecto.Adapters.SQL.query!(TestRepo, sql)
end

{:ok, _} = AshAuthentication.AgentSpaces.TestWeb.Endpoint.start_link()

Ecto.Adapters.SQL.Sandbox.mode(TestRepo, :manual)
ExUnit.start()
