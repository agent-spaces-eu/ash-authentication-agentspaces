defmodule AshAuthentication.Strategy.AgentSpacesTest do
  use AshAuthentication.AgentSpaces.DataCase, async: true

  import ExUnit.CaptureLog

  alias AshAuthentication.AgentSpaces
  alias AshAuthentication.Errors.AuthenticationFailed

  defp sign_in(resource \\ TestUser, fields), do: AgentSpaces.sign_in(resource, identity(fields))

  defp users(resource \\ TestUser), do: Ash.read!(resource, authorize?: false)

  describe "the strategy" do
    test "fills the defaults from the resource" do
      strategy = AshAuthentication.Info.strategy!(TestUser, :agentspaces)

      assert %{
               sub_attribute: :portal_sub,
               email_attribute: :email,
               name_attribute: :name,
               locale_attribute: :locale,
               identity: :unique_portal_sub,
               register: :always,
               link_by_email?: true,
               sign_in_action_name: :sign_in_with_agentspaces,
               register_action_name: :register_with_agentspaces,
               update_action_name: :update_from_agentspaces,
               resource: TestUser
             } = strategy

      # The attributes and identity named, and name filling switched off.
      assert %{
               name: :portal,
               sub_attribute: :sub,
               email_attribute: :mail,
               name_attribute: false,
               locale_attribute: false,
               identity: :by_sub,
               sign_in_action_name: :sign_in_with_portal
             } = AshAuthentication.Info.strategy!(OpenUser, :portal)

      {:ok, user} = sign_in(OpenUser, sub: "u1", email: "a@b.c", name: "Ada")
      assert {user.mail, user.name} == {"a@b.c", nil}

      # ApprovedUser has no locale attribute: nothing fills it.
      assert %{locale_attribute: false, register: :approved, link_by_email?: false} =
               AshAuthentication.Info.strategy!(ApprovedUser, :agentspaces)
    end

    test "has no phases, routes or tokens: the edge did the signing in" do
      strategy = AshAuthentication.Info.strategy!(TestUser, :agentspaces)
      conn = Plug.Test.conn(:get, "/")

      assert AshAuthentication.Strategy.name(strategy) == :agentspaces
      assert AshAuthentication.Strategy.phases(strategy) == []
      assert AshAuthentication.Strategy.routes(strategy) == []
      assert AshAuthentication.Strategy.actions(strategy) == [:sign_in, :approve_signup]
      assert AshAuthentication.Strategy.plug(strategy, :sign_in, conn) == conn
      assert AshAuthentication.Strategy.method_for_phase(strategy, :sign_in) == :get
      refute AshAuthentication.Strategy.tokens_required?(strategy)
      assert %Spark.Dsl.Entity{name: :agentspaces} = AshAuthentication.Strategy.AgentSpaces.dsl()
    end

    test "adds its actions, and registers them with ash_authentication" do
      for action <- [
            :sign_in_with_agentspaces,
            :register_with_agentspaces,
            :update_from_agentspaces
          ] do
        assert Ash.Resource.Info.action(TestUser, action)

        assert {:ok, %AshAuthentication.Strategy.AgentSpaces{}} =
                 AshAuthentication.Info.strategy_for_action(TestUser, action)
      end

      assert %{type: :create, upsert?: true, upsert_identity: :unique_portal_sub} =
               Ash.Resource.Info.action(TestUser, :register_with_agentspaces)
    end
  end

  describe "sign-in" do
    test "the first request makes the user, from the identity's fields" do
      {result, writes} =
        count_writes(fn ->
          sign_in(sub: "u1", email: "ada@example.com", name: "Ada", locale: "nl")
        end)

      assert {:ok, user} = result
      assert writes == 1
      assert user.portal_sub == "u1"
      assert to_string(user.email) == "ada@example.com"
      assert user.name == "Ada"
      assert user.locale == "nl"
      assert [%{id: id}] = users()
      assert id == user.id
    end

    test "the user carries the identity, for policies" do
      {:ok, user} = sign_in(sub: "u1", kind: :oauth, scope: ["mcp"])

      assert %AgentSpaces.Identity{sub: "u1", kind: :oauth, scope: ["mcp"]} =
               AgentSpaces.identity(user)

      assert user.__metadata__.agentspaces_identity == AgentSpaces.identity(user)
      assert AgentSpaces.identity(nil) == nil
    end

    test "later requests only read" do
      {:ok, first} = sign_in(sub: "u1", email: "ada@example.com", name: "Ada")

      {result, writes} =
        count_writes(fn -> sign_in(sub: "u1", email: "ada@example.com", name: "Ada") end)

      assert {:ok, user} = result
      assert user.id == first.id
      assert writes == 0
    end

    test "a changed email, name or locale updates the user" do
      {:ok, first} = sign_in(sub: "u1", email: "ada@example.com", name: "Ada")

      {result, writes} =
        count_writes(fn ->
          sign_in(sub: "u1", email: "ada@lovelace.org", name: "Ada Lovelace", locale: "en")
        end)

      assert {:ok, user} = result
      assert writes == 1
      assert user.id == first.id
      assert to_string(user.email) == "ada@lovelace.org"
      assert {user.name, user.locale} == {"Ada Lovelace", "en"}
      assert [_] = users()
    end

    test "an absent email or name never overwrites what the user has" do
      {:ok, _} = sign_in(sub: "u1", email: "ada@example.com", name: "Ada", locale: "nl")

      {result, writes} = count_writes(fn -> sign_in(sub: "u1") end)

      assert {:ok, user} = result
      assert writes == 0
      assert {to_string(user.email), user.name, user.locale} == {"ada@example.com", "Ada", "nl"}
    end

    test "an email another user has already is not taken: the request signs in, with the old email" do
      {:ok, _} = sign_in(sub: "u1", email: "ada@example.com")
      {:ok, _} = sign_in(sub: "u2", email: "grace@example.com")

      log =
        capture_log(fn ->
          assert {:ok, user} = sign_in(sub: "u2", email: "ada@example.com", name: "Grace")
          assert to_string(user.email) == "grace@example.com"
          assert user.name == "Grace"
        end)

      assert log =~
               ~s(could not set the email of AshAuthentication.AgentSpaces.TestUser for portal user "u2")
    end

    test "a new user whose email another user has gets none" do
      {:ok, _} = sign_in(OpenUser, sub: "u1", email: "ada@example.com")

      log =
        capture_log(fn ->
          assert {:ok, user} = sign_in(OpenUser, sub: "u2", email: "ada@example.com")
          assert {user.sub, user.mail} == {"u2", nil}
        end)

      assert log =~ "could not set the email"
      assert [_, _] = users(OpenUser)
    end

    test "two first requests at once make one user: register upserts on sub" do
      attributes = %{portal_sub: "u1", email: "ada@example.com"}

      for _ <- 1..2 do
        TestUser
        |> Ash.Changeset.for_create(:register_with_agentspaces, attributes, authorize?: false)
        |> Ash.create!()
      end

      assert [%{portal_sub: "u1"}] = users()
    end
  end

  describe "linking by email" do
    test "a new sub takes the user of its email when that user has no sub yet" do
      existing =
        TestUser
        |> Ash.Changeset.for_create(:create, %{email: "ada@example.com", name: "Ada"})
        |> Ash.create!()

      assert {:ok, user} = sign_in(sub: "u1", email: "ADA@example.com", locale: "nl")
      assert user.id == existing.id
      assert {user.portal_sub, user.name, user.locale} == {"u1", "Ada", "nl"}
      assert [_] = users()
    end

    test "a user linked to another sub is refused, never relinked" do
      {:ok, ada} = sign_in(sub: "u1", email: "ada@example.com")

      assert {:error, %AuthenticationFailed{caused_by: %{message: message}}} =
               sign_in(sub: "u2", email: "ada@example.com")

      assert message =~ "linked to another portal account"
      assert [%{id: id, portal_sub: "u1"}] = users()
      assert id == ada.id
    end

    test "is off by default: a new sub with a known email is not linked" do
      ApprovedUser
      |> Ash.Changeset.for_create(:create, %{portal_sub: "u1", email: "ada@example.com"})
      |> Ash.create!()

      assert {:error, %AuthenticationFailed{}} =
               sign_in(ApprovedUser, sub: "u2", email: "ada@example.com")
    end
  end

  describe "refusals" do
    test "two users of one email are no one to link to" do
      for _ <- 1..2 do
        LooseUser
        |> Ash.Changeset.for_create(:create, %{email: "ada@example.com"})
        |> Ash.create!()
      end

      assert {:error, %AuthenticationFailed{caused_by: %{message: message}}} =
               sign_in(LooseUser, sub: "u1", email: "ada@example.com")

      assert message =~ "more than one user for :email"
    end

    test "a write the resource refuses refuses the sign-in" do
      assert {:error, %AuthenticationFailed{caused_by: %Ash.Error.Invalid{}}} =
               sign_in(LooseUser, sub: "u1", locale: "nl-BE")
    end

    test "the sign-in's reads and writes keep the caller's shared context" do
      context = %{shared: %{team: "a"}}

      for sub <- ["u1", "u1", "u2"], email <- ["ada@example.com", "grace@example.com"] do
        assert {:ok, %{portal_sub: ^sub, team: "a"}} =
                 AgentSpaces.sign_in(TeamUser, identity(sub: sub, email: email), context: context)
      end

      assert {:error, _} = sign_in(TeamUser, sub: "u1")
    end

    test "an email the resource refuses for another reason than a conflict refuses the sign-in" do
      long = String.duplicate("a", 40) <> "@example.com"
      {:ok, _} = sign_in(LooseUser, sub: "u1", email: "ada@example.com")

      assert {:error, %AuthenticationFailed{caused_by: %Ash.Error.Invalid{}}} =
               sign_in(LooseUser, sub: "u1", email: long)

      assert {:error, %AuthenticationFailed{caused_by: %Ash.Error.Invalid{}}} =
               sign_in(LooseUser, sub: "u2", email: long)

      assert [%{email: "ada@example.com"}] = users(LooseUser)
    end

    test "a resource without the strategy is a mistake" do
      assert_raise ArgumentError, ~r/No agentspaces strategy/, fn ->
        sign_in(AshAuthentication.AgentSpaces.NoStrategyUser, sub: "u1")
      end
    end
  end

  describe "register" do
    test ":approved signs in a user that exists, and makes none" do
      ApprovedUser
      |> Ash.Changeset.for_create(:create, %{portal_sub: "u1"})
      |> Ash.create!()

      assert {:ok, %{portal_sub: "u1", email: "ada@example.com", name: "Ada"}} =
               sign_in(ApprovedUser,
                 sub: "u1",
                 email: "ada@example.com",
                 name: "Ada",
                 locale: "nl"
               )

      assert {:error, %AuthenticationFailed{caused_by: %{message: message}}} =
               sign_in(ApprovedUser, sub: "u2")

      assert message =~ "registration is :approved"
      assert [_] = users(ApprovedUser)
    end
  end

  describe "the sign-in action" do
    test "can be run as any action, with the identity as its argument" do
      assert {:ok, %TestUser{portal_sub: "u1"}} =
               TestUser
               |> Ash.ActionInput.for_action(:sign_in_with_agentspaces, %{
                 identity: identity(sub: "u1")
               })
               |> Ash.run_action()
    end

    test "through the strategy, refuses params without an identity" do
      strategy = AshAuthentication.Info.strategy!(TestUser, :agentspaces)

      assert {:error, %AuthenticationFailed{caused_by: %{message: "no identity given"}}} =
               AshAuthentication.Strategy.action(strategy, :sign_in, %{}, [])
    end

    test "names the strategy when asked to" do
      assert {:ok, _} =
               AgentSpaces.sign_in(TestUser, identity(sub: "u1"), strategy: :agentspaces)
    end
  end
end
