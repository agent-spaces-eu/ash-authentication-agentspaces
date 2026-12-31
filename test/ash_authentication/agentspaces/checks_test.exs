defmodule AshAuthentication.AgentSpaces.ChecksTest do
  use ExUnit.Case, async: true

  import AshAuthentication.AgentSpaces.Test

  alias AshAuthentication.AgentSpaces.Checks.{Kind, Scope}

  defmodule Guarded do
    @moduledoc false
    # Reading is for browsers or for OAuth clients with the mcp scope; writing for browsers.
    use Ash.Resource,
      domain: AshAuthentication.AgentSpaces.OpenDomain,
      validate_domain_inclusion?: false,
      authorizers: [Ash.Policy.Authorizer]

    actions do
      action :look, :string do
        run fn _input, _context -> {:ok, "seen"} end
      end

      action :change, :string do
        run fn _input, _context -> {:ok, "changed"} end
      end
    end

    policies do
      policy action(:look) do
        authorize_if {Kind, kinds: [:session]}
        authorize_if {Scope, scope: "mcp"}
      end

      policy action(:change) do
        authorize_if {Kind, kinds: :session}
      end
    end
  end

  defp actor(fields) do
    Ash.Resource.put_metadata(
      %{id: "u1", __metadata__: %{}},
      :agentspaces_identity,
      identity(fields)
    )
  end

  defp run(action, actor) do
    Guarded
    |> Ash.ActionInput.for_action(action, %{}, actor: actor)
    |> Ash.run_action()
  end

  test "kind and scope checks in policies" do
    session = actor(sub: "u1")
    mcp = actor(sub: "u1", kind: :oauth, scope: ["mcp"])
    api = actor(sub: "u1", kind: :oauth, scope: ["api"])

    assert {:ok, "seen"} = run(:look, session)
    assert {:ok, "seen"} = run(:look, mcp)
    assert {:error, %Ash.Error.Forbidden{}} = run(:look, api)

    assert {:ok, "changed"} = run(:change, session)
    assert {:error, %Ash.Error.Forbidden{}} = run(:change, mcp)
  end

  test "an actor without a portal identity never matches" do
    assert {:error, %Ash.Error.Forbidden{}} = run(:look, %{id: "u1", __metadata__: %{}})
    assert {:error, %Ash.Error.Forbidden{}} = run(:look, nil)
    refute Kind.match?(nil, %{}, kinds: [:session])
    refute Scope.match?(nil, %{}, scope: "mcp")
  end

  test "describe themselves" do
    assert Kind.describe(kinds: [:oauth]) =~ "[:oauth]"
    assert Scope.describe(scope: "mcp") =~ "\"mcp\""
  end
end
