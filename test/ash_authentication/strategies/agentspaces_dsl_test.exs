defmodule AshAuthentication.Strategy.AgentSpacesDslTest do
  use ExUnit.Case, async: true

  # A resource with the strategy, with `strategy` and `attributes` as given, compiled now.
  defp compile(strategy, attributes, identities \\ "identity :unique_portal_sub, [:portal_sub]") do
    name = "AshAuthentication.AgentSpaces.Dsl#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{name} do
      use Ash.Resource,
        domain: AshAuthentication.AgentSpaces.OpenDomain,
        validate_domain_inclusion?: false,
        data_layer: AshPostgres.DataLayer,
        extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

      postgres do
        table "users"
        repo AshAuthentication.AgentSpaces.TestRepo
      end

      authentication do
        strategies do
          #{strategy}
        end
      end

      attributes do
        uuid_primary_key :id
        #{attributes}
      end

      identities do
        #{identities}
      end
    end
    """)

    Module.concat([name])
  end

  test "needs the sub attribute" do
    assert_raise Spark.Error.DslError, ~r/does not define an attribute named `:portal_sub`/, fn ->
      compile("agentspaces()", "attribute :sub, :string, public?: true", "")
    end
  end

  test "needs an identity on the sub attribute alone" do
    assert_raise Spark.Error.DslError, ~r/needs an identity on `:portal_sub` alone/, fn ->
      compile(
        "agentspaces()",
        "attribute :portal_sub, :string, public?: true\nattribute :portal, :string, public?: true",
        "identity :both, [:portal, :portal_sub]"
      )
    end

    assert_raise Spark.Error.DslError, ~r/\(named `:other`\)/, fn ->
      compile(
        "agentspaces do\nidentity :other\nend",
        "attribute :portal_sub, :string, public?: true"
      )
    end
  end

  test "an attribute named explicitly must exist" do
    assert_raise Spark.Error.DslError, ~r/does not define an attribute named `:mail`/, fn ->
      compile(
        "agentspaces do\nemail_attribute :mail\nend",
        "attribute :portal_sub, :string, public?: true"
      )
    end
  end

  test "linking by email needs an email attribute" do
    assert_raise Spark.Error.DslError, ~r/needs an email attribute/, fn ->
      compile(
        "agentspaces do\nlink_by_email? true\nend",
        "attribute :portal_sub, :string, public?: true"
      )
    end
  end

  test "keeps an action the resource defines itself" do
    module =
      compile(
        "agentspaces do\nemail_attribute :email\nname_attribute false\nend",
        """
        attribute :portal_sub, :string, public?: true
        attribute :email, :string, public?: true
        attribute :name, :string, public?: true
        end

        actions do
          create :register_with_agentspaces do
            accept [:portal_sub]
            upsert? true
            upsert_identity :unique_portal_sub
          end
        """
      )

    assert %{accept: [:portal_sub]} = Ash.Resource.Info.action(module, :register_with_agentspaces)

    assert %{accept: [:portal_sub, :email]} =
             Ash.Resource.Info.action(module, :update_from_agentspaces)
  end

  test "adds the approval action, and keeps the resource's own" do
    resource = compile("agentspaces()", "attribute :portal_sub, :string, public?: true")

    assert %{type: :action, run: {AshAuthentication.Strategy.AgentSpaces.ApproveSignup, _}} =
             Ash.Resource.Info.action(resource, :approve_signup)

    resource =
      compile(
        "agentspaces do\n approve_action_name :let_in\n end",
        "attribute :portal_sub, :string, public?: true"
      )

    assert Ash.Resource.Info.action(resource, :let_in)
    refute Ash.Resource.Info.action(resource, :approve_signup)
  end

  test "approve_with and an approve_signup action of the resource's own are two rules" do
    assert_raise Spark.Error.DslError,
                 ~r/`approve_with` makes the `:approve_signup` action/,
                 fn ->
                   name = "AshAuthentication.AgentSpaces.Dsl#{System.unique_integer([:positive])}"

                   Code.compile_string("""
                   defmodule #{name} do
                     use Ash.Resource,
                       domain: AshAuthentication.AgentSpaces.OpenDomain,
                       validate_domain_inclusion?: false,
                       data_layer: AshPostgres.DataLayer,
                       extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

                     postgres do
                       table "users"
                       repo AshAuthentication.AgentSpaces.TestRepo
                     end

                     authentication do
                       strategies do
                         agentspaces do
                           approve_with fn _input, _context -> {:ok, AshAuthentication.AgentSpaces.Approval.approved()} end
                         end
                       end
                     end

                     actions do
                       action :approve_signup, :struct do
                         run fn _input, _context -> {:ok, nil} end
                       end
                     end

                     attributes do
                       uuid_primary_key :id
                       attribute :portal_sub, :string, public?: true
                     end

                     identities do
                       identity :unique_portal_sub, [:portal_sub]
                     end
                   end
                   """)
                 end
  end

  test "via_attribute defaults to :via when the resource has it, and the register action accepts it" do
    resource =
      compile(
        "agentspaces()",
        "attribute :portal_sub, :string, public?: true\n attribute :via, :string, public?: true"
      )

    assert {:ok, %{via_attribute: :via}} = AshAuthentication.Info.strategy(resource, :agentspaces)
    assert :via in Ash.Resource.Info.action(resource, :register_with_agentspaces).accept

    resource = compile("agentspaces()", "attribute :portal_sub, :string, public?: true")

    assert {:ok, %{via_attribute: false}} =
             AshAuthentication.Info.strategy(resource, :agentspaces)
  end

  test "signup_data_attributes must exist, and the register action accepts them" do
    assert_raise Spark.Error.DslError, ~r/does not define an attribute named `:role`/, fn ->
      compile(
        "agentspaces do\n signup_data_attributes [:role]\n end",
        "attribute :portal_sub, :string, public?: true"
      )
    end

    resource =
      compile(
        "agentspaces do\n signup_data_attributes [:role]\n end",
        "attribute :portal_sub, :string, public?: true\n attribute :role, :string, public?: true"
      )

    assert :role in Ash.Resource.Info.action(resource, :register_with_agentspaces).accept
  end
end
