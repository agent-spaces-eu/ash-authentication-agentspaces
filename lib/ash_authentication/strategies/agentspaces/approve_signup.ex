defmodule AshAuthentication.Strategy.AgentSpaces.ApproveSignup do
  @moduledoc """
  The default `approve_signup` action: approves members of the portal's organization
  (`via: "agentspaces"`) and anyone who comes with an invite or a sign-up link of the app
  (the app made those itself), and refuses everyone else. An app with another rule defines
  the action itself (`AshAuthentication.AgentSpaces.Approval`).
  """

  use Ash.Resource.Actions.Implementation

  alias AshAuthentication.AgentSpaces.Approval

  @refused "To sign up for this app, please use an invitation or a sign-up link. " <>
             "If you’re a member of the organization, you can sign in with AgentSpaces."

  @impl true
  def run(input, _opts, _context) do
    args = input.arguments

    if args[:via] in ["agentspaces", "invite"] or is_map(args[:invite]) or
         is_map(args[:signup_link]),
       do: {:ok, Approval.approved()},
       else: {:ok, Approval.refused(@refused)}
  end
end
