defmodule AshAuthentication.AgentSpaces.SignupPlugTest do
  use AshAuthentication.AgentSpaces.DataCase, async: true

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Plug.Test, only: [conn: 3]

  alias AshAuthentication.AgentSpaces
  alias AshAuthentication.AgentSpaces.{Approval, SignupPlug}

  @endpoint AshAuthentication.AgentSpaces.TestWeb.Endpoint
  @path "/.well-known/agentspaces/web-portal/v1/signup"

  defmodule Pending do
    @moduledoc false
    # Its own rule: every sign-up waits for an admin; its users are never made at sign-in.
    use Ash.Resource,
      domain: AshAuthentication.AgentSpaces.OpenDomain,
      validate_domain_inclusion?: false,
      data_layer: AshPostgres.DataLayer,
      extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

    authentication do
      strategies do
        agentspaces()
      end
    end

    postgres do
      table "approved_users"
      repo AshAuthentication.AgentSpaces.TestRepo
    end

    actions do
      defaults [:read]

      action :approve_signup, :struct do
        constraints instance_of: Approval
        argument :sub, :string, allow_nil?: false
        argument :email, :string
        argument :via, :string
        argument :locale, :string
        argument :data, :map
        argument :invite, :map
        argument :signup_link, :map

        run fn input, _context ->
          case input.arguments.email do
            "wrong@example.com" -> {:ok, :not_an_approval}
            _ -> {:ok, Approval.pending("An admin lets you in within a day.")}
          end
        end
      end
    end

    attributes do
      uuid_primary_key :id
      attribute :portal_sub, :string, allow_nil?: false, public?: true
      attribute :email, :string, public?: true
    end

    identities do
      identity :unique_portal_sub, [:portal_sub]
    end
  end

  defmodule Rule do
    @moduledoc false
    # The app's own rule as approve_with: the strategy makes the action; via is recorded.
    use Ash.Resource,
      domain: AshAuthentication.AgentSpaces.OpenDomain,
      validate_domain_inclusion?: false,
      data_layer: AshPostgres.DataLayer,
      extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

    authentication do
      strategies do
        agentspaces do
          approve_with(fn input, _context ->
            if input.arguments[:email] == "ada@example.com",
              do: {:ok, Approval.approved()},
              else: {:ok, Approval.refused("Not on the list.")}
          end)
        end
      end
    end

    postgres do
      table "approved_users"
      repo AshAuthentication.AgentSpaces.TestRepo
    end

    actions do
      defaults [:read]
    end

    attributes do
      uuid_primary_key :id
      attribute :portal_sub, :string, allow_nil?: false, public?: true
      attribute :email, :string, public?: true
      attribute :via, :string, public?: true
    end

    identities do
      identity :unique_portal_sub, [:portal_sub]
    end
  end

  defmodule NoRegister do
    @moduledoc false
    # Only users that exist: an approval records nothing.
    use Ash.Resource,
      domain: AshAuthentication.AgentSpaces.OpenDomain,
      validate_domain_inclusion?: false,
      data_layer: AshPostgres.DataLayer,
      extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

    authentication do
      strategies do
        agentspaces do
          register false
        end
      end
    end

    postgres do
      table "approved_users"
      repo AshAuthentication.AgentSpaces.TestRepo
    end

    actions do
      defaults [:read]
    end

    attributes do
      uuid_primary_key :id
      attribute :portal_sub, :string, allow_nil?: false, public?: true
      attribute :email, :string, public?: true
    end

    identities do
      identity :unique_portal_sub, [:portal_sub]
    end
  end

  defp service(conn \\ build_conn()), do: put_identity(conn, sub: "auth-service", kind: :service)

  defp signup(body, conn \\ service()) do
    conn
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> post(@path, Jason.encode!(body))
  end

  defp users, do: Ash.read!(ApprovedUser, authorize?: false)

  test "approves a member signing in with AgentSpaces, and records the user" do
    conn = signup(%{v: 1, sub: "s1", email: "ada@example.com", via: "agentspaces", locale: "nl"})

    assert json_response(conn, 200) == %{"approved" => true}
    assert [%{portal_sub: "s1", email: "ada@example.com"}] = users()

    # register :approved: the approved sub now signs in.
    assert {:ok, %{portal_sub: "s1"}} =
             AgentSpaces.sign_in(ApprovedUser, identity(sub: "s1"))
  end

  test "refuses anyone else, with a reason for the person signing up" do
    conn = signup(%{v: 1, sub: "s1", email: "ada@example.com", via: "password"})

    assert %{"approved" => false, "reason" => reason} = json_response(conn, 200)
    assert reason =~ "invitation"
    refute Map.has_key?(json_response(conn, 200), "pending")
    assert users() == []
  end

  test "approves an invite and a sign-up link, with their data on the user" do
    conn =
      signup(%{
        v: 1,
        sub: "s1",
        email: "ada.work@example.com",
        via: "google",
        invite: %{id: "i1", email: "ada@example.com", data: %{role: "admin", other: "x"}}
      })

    assert json_response(conn, 200) == %{"approved" => true}

    conn =
      signup(%{
        v: 1,
        sub: "s2",
        email: "bob@example.com",
        via: "password",
        signup_link: %{id: "l1", data: %{role: "member"}}
      })

    assert json_response(conn, 200) == %{"approved" => true}

    assert [{"s1", "ada.work@example.com", "admin"}, {"s2", "bob@example.com", "member"}] =
             users() |> Enum.map(&{&1.portal_sub, &1.email, &1.role}) |> Enum.sort()
  end

  test "approve_signup/2 answers the call's body directly, with atom or string keys" do
    assert {:ok, %Approval{status: :approved}} =
             AgentSpaces.approve_signup(ApprovedUser, %{"v" => 1, sub: "s1", via: "agentspaces"})

    assert [%{portal_sub: "s1"}] = users()
  end

  test "approve_signup/2 takes atom keys in the invite's and sign-up link's data too" do
    assert {:ok, %Approval{status: :approved}} =
             AgentSpaces.approve_signup(ApprovedUser, %{
               sub: "s1",
               invite: %{id: "i1", data: %{role: "viewer"}}
             })

    assert {:ok, %Approval{status: :approved}} =
             AgentSpaces.approve_signup(ApprovedUser, %{
               sub: "s2",
               signup_link: %{"id" => "l1", "data" => %{role: "member"}}
             })

    assert [{"s1", "viewer"}, {"s2", "member"}] =
             users() |> Enum.map(&{&1.portal_sub, &1.role}) |> Enum.sort()
  end

  test "is idempotent on sub, and a repeat updates the record" do
    body = %{v: 1, sub: "s1", email: "ada@example.com", via: "agentspaces"}
    assert json_response(signup(body), 200) == %{"approved" => true}

    assert json_response(signup(%{body | email: "ada@lovelace.org"}), 200) == %{
             "approved" => true
           }

    assert [%{portal_sub: "s1", email: "ada@lovelace.org"}] = users()
  end

  test "answers a pending approval, and records nothing" do
    conn = post_to(Pending, %{v: 1, sub: "s1", email: "ada@example.com", via: "password"})

    assert json_response(conn, 200) == %{
             "approved" => false,
             "pending" => true,
             "reason" => "An admin lets you in within a day."
           }

    assert users() == []
  end

  test "an approval action that answers something else is a failure" do
    log =
      capture_log(fn ->
        conn = post_to(Pending, %{v: 1, sub: "s1", email: "wrong@example.com"})
        assert json_response(conn, 503)
      end)

    assert log =~ "must return an AshAuthentication.AgentSpaces.Approval"
  end

  test "approve_with is the app's rule: the strategy makes the action, and via is recorded" do
    assert %Ash.Resource.Actions.Action{arguments: arguments} =
             Ash.Resource.Info.action(Rule, :approve_signup)

    assert Enum.map(arguments, & &1.name) ==
             [:sub, :email, :via, :locale, :data, :invite, :signup_link]

    assert {:ok, %Approval{status: :approved}} =
             AgentSpaces.approve_signup(Rule, %{
               sub: "s1",
               email: "ada@example.com",
               via: "password"
             })

    assert [%{portal_sub: "s1", email: "ada@example.com", via: "password"}] =
             Ash.read!(Rule, authorize?: false)

    assert {:ok, %Approval{status: :refused, reason: "Not on the list."}} =
             AgentSpaces.approve_signup(Rule, %{
               sub: "s2",
               email: "bob@example.com",
               via: "agentspaces"
             })

    assert [_] = Ash.read!(Rule, authorize?: false)
  end

  test "register false approves without recording" do
    conn = post_to(NoRegister, %{v: 1, sub: "s1", email: "ada@example.com", via: "agentspaces"})
    assert json_response(conn, 200) == %{"approved" => true}
    assert users() == []
  end

  test "a failing database answers 503" do
    log =
      capture_log(fn ->
        conn =
          post_to(AshAuthentication.AgentSpaces.UnreachableUser, %{
            v: 1,
            sub: "s1",
            via: "agentspaces"
          })

        assert json_response(conn, 503) == %{"error" => "try again shortly"}
      end)

    assert log =~ "sign-up approval of \"s1\" failed"
  end

  test "takes only the auth service" do
    body = %{v: 1, sub: "s1", via: "agentspaces"}

    conn = signup(body, put_identity(build_conn(), sub: "u1"))
    assert json_response(conn, 403)["error"] =~ "not kind session"

    assert json_response(signup(body, build_conn()), 401)

    bad = Base.url_encode64(~s({"v":2,"sub":"s","kind":"service"}), padding: false)
    conn = signup(body, Plug.Conn.put_req_header(build_conn(), "x-agentspaces-identity", bad))
    assert json_response(conn, 401)
    assert users() == []
  end

  test "refuses a body it can't read" do
    assert json_response(signup(%{v: 2, sub: "s1"}), 400)["error"] =~ "unknown version"
    assert json_response(signup(%{sub: "s1"}), 400)["error"] =~ "no version"
    assert json_response(signup(%{v: 1}), 400)["error"] =~ "no sub"

    conn =
      service()
      |> Plug.Conn.put_req_header("content-type", "text/plain")
      |> post(@path, "not json")

    assert json_response(conn, 400)["error"] =~ "JSON object"
  end

  test "reads the body itself without Plug.Parsers, and takes POST only" do
    body = Jason.encode!(%{v: 1, sub: "s1", via: "agentspaces"})
    opts = SignupPlug.init(resource: ApprovedUser)

    conn = conn(:post, @path, body) |> service() |> SignupPlug.call(opts)
    assert conn.status == 200
    assert Jason.decode!(conn.resp_body) == %{"approved" => true}

    conn = conn(:post, @path, "[1]") |> service() |> SignupPlug.call(opts)
    assert conn.status == 400

    large = Jason.encode!(%{v: 1, sub: "s1", padding: String.duplicate("x", 70_000)})
    conn = conn(:post, @path, large) |> service() |> SignupPlug.call(opts)
    assert conn.status == 400
    assert conn.resp_body =~ "at most 64 kB"

    conn = conn(:get, SignupPlug.path(), "") |> service() |> SignupPlug.call(opts)
    assert conn.status == 405
    assert Plug.Conn.get_resp_header(conn, "allow") == ["POST"]
  end

  defp post_to(resource, body) do
    conn(:post, @path, Jason.encode!(body))
    |> service()
    |> SignupPlug.call(SignupPlug.init(resource: resource))
  end
end
