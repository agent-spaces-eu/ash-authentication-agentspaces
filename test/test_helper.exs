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
      \#{AshPostgres.MigrationGenerator.AshFunctions.install(nil)}
    end
  end
  """)

Ecto.Migrator.run(TestRepo, [{1, migration}], :up, all: true, log: false)

for sql <- [
      "CREATE EXTENSION IF NOT EXISTS citext",
      "DROP TABLE IF EXISTS users, approved_users, open_users, loose_users",
      """
      CREATE TABLE users (
        id uuid PRIMARY KEY, portal_sub text UNIQUE, email citext UNIQUE, name text, locale text
      )
      """,
      """
      CREATE TABLE approved_users (
        id uuid PRIMARY KEY, portal_sub text NOT NULL UNIQUE, email text, name text, role text, via text
      )
      """,
      """
      CREATE TABLE loose_users (id uuid PRIMARY KEY, portal_sub text UNIQUE, email text, locale text)
      """,
      """
      CREATE TABLE open_users (id uuid PRIMARY KEY, sub text NOT NULL UNIQUE, mail text UNIQUE, name text)
      """
    ] do
  Ecto.Adapters.SQL.query!(TestRepo, sql)
end

{:ok, _} = AshAuthentication.AgentSpaces.TestWeb.Endpoint.start_link()

Ecto.Adapters.SQL.Sandbox.mode(TestRepo, :manual)
ExUnit.start()
