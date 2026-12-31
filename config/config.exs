import Config

if config_env() == :test do
  config :ash_authentication_agentspaces, ecto_repos: [AshAuthentication.AgentSpaces.TestRepo]

  config :ash_authentication_agentspaces, AshAuthentication.AgentSpaces.TestRepo,
    username: System.get_env("PGUSER", "postgres"),
    password: System.get_env("PGPASSWORD", "postgres"),
    hostname: System.get_env("PGHOST", "localhost"),
    database: "ash_authentication_agentspaces_test#{System.get_env("MIX_TEST_PARTITION")}",
    pool: Ecto.Adapters.SQL.Sandbox,
    pool_size: 10,
    log: false

  config :ash_authentication_agentspaces, AshAuthentication.AgentSpaces.TestWeb.Endpoint,
    secret_key_base: String.duplicate("test-secret-key-base-", 4),
    live_view: [signing_salt: "test-lv-salt"],
    render_errors: [formats: [html: AshAuthentication.AgentSpaces.TestWeb.Errors]],
    server: false

  config :phoenix, :json_library, Jason

  config :ash, disable_async?: true, default_string_length_count: :codepoints
  config :logger, level: :warning
end
