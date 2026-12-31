defmodule AshAuthentication.AgentSpaces.MixProject do
  use Mix.Project

  @source_url "https://github.com/agent-spaces-eu/ash-authentication-agentspaces"
  @docs_url "https://docs.agent-spaces.eu"

  # CI writes VERSION when it releases; a checkout without one is a development build.
  @version (case File.read(Path.join(__DIR__, "VERSION")) do
              {:ok, v} -> String.trim(v)
              {:error, _} -> "0.0.0-dev"
            end)

  def project do
    [
      app: :ash_authentication_agentspaces,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      consolidate_protocols: Mix.env() != :test,
      deps: deps(),
      description:
        "An ash_authentication strategy for Elixir apps behind an AgentSpaces web portal: " <>
          "the identity the portal's edge passes on becomes the app's user and Ash actor.",
      package: package(),
      docs: docs(),
      name: "AshAuthentication.AgentSpaces",
      source_url: @source_url,
      homepage_url: @docs_url
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ash, "~> 3.5"},
      {:ash_authentication, ">= 5.0.0-rc.22 and < 6.0.0"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"},
      {:phoenix_live_view, "~> 1.0", optional: true},
      {:igniter, "~> 0.9", optional: true},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phx_new, "~> 1.8", only: :test},
      {:simple_sat, "~> 0.1", only: :test},
      {:ash_postgres, "~> 2.6", only: [:dev, :test]},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      files:
        ~w(lib priv package.json mix.exs README.md LICENSE CHANGELOG.md VERSION .formatter.exs),
      links: %{
        "Documentation" => @docs_url,
        "Web portals" => "#{@docs_url}/building-blocks/web-portals/",
        "GitHub" => @source_url
      }
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "guides/getting-started.md", "CHANGELOG.md"],
      source_ref: "v#{@version}"
    ]
  end
end
