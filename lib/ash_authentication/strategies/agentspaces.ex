defmodule AshAuthentication.Strategy.AgentSpaces do
  @moduledoc """
  Strategy for apps behind an AgentSpaces web portal: the identity the portal's edge passes
  on (`AshAuthentication.AgentSpaces.Identity`) signs the user in, on every request. There
  are no tokens, no session and no password: the edge did the signing in.

  Add the extension and the strategy to the user resource, with an attribute for the
  portal's `sub` and an identity on it:

  ```elixir
  defmodule MyApp.Accounts.User do
    use Ash.Resource,
      domain: MyApp.Accounts,
      data_layer: AshPostgres.DataLayer,
      extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

    authentication do
      strategies do
        agentspaces do
          register :always
        end
      end
    end

    attributes do
      uuid_primary_key :id
      attribute :portal_sub, :string, allow_nil?: false, public?: true
      attribute :email, :ci_string, public?: true
      attribute :name, :string, public?: true
      attribute :locale, :string, public?: true
    end

    identities do
      identity :unique_portal_sub, [:portal_sub]
      identity :unique_email, [:email]
    end
  end
  ```

  The strategy adds three actions unless the resource defines them:

    * `sign_in_with_agentspaces`, a generic action that takes the decoded `identity` and
      returns the user: a read by `sub`, and a write only when the user is new or their
      email, name or locale changed. The user carries the identity in its metadata
      (`user.__metadata__.agentspaces_identity`), so policies can see `kind` and `scope`.
    * `register_with_agentspaces`, the create it uses for a new user: an upsert on the
      `sub` identity, so two first requests at once make one user.
    * `update_from_agentspaces`, the update it uses for a changed email, name or locale, and
      to link a user by email.

  Email, name and locale fill in and update the user, and are never overwritten with an
  absent value. When a changed email belongs to another user already, the request still
  signs in, with the old email kept.

  Whether a person without a user record gets one is `register`:

    * `:always` - anyone the portal signed in gets one on their first request.
    * `:approved` (the default) - only one the app approved at sign-up: the sign-up
      approval call makes the user record, and sign-in does not.
    * `false` - only users that exist already.

  With `link_by_email? true`, a `sub` without a user, whose identity has an email, takes the
  user of that email when it has no `sub` yet (one made before the portal, say). A user
  linked to another `sub` already is refused, never relinked.

  ## Sign-up approval

  A fourth action, `approve_signup`, answers the portal's sign-up approval call
  (`AshAuthentication.AgentSpaces.SignupPlug`): a generic action returning an
  `AshAuthentication.AgentSpaces.Approval`. The default approves members signing in with
  AgentSpaces and anyone with an invite or a sign-up link of the app, and refuses the
  rest. An app's own rule is `approve_with`, the action's `run`; the strategy makes the
  action and its arguments around it:

  ```elixir
  agentspaces do
    approve_with fn input, _context ->
      if input.arguments[:via] == "agentspaces",
        do: {:ok, AshAuthentication.AgentSpaces.Approval.approved()},
        else: {:ok, AshAuthentication.AgentSpaces.Approval.refused("Members only.")}
    end
  end
  ```

  (A resource that defines the action itself keeps it.) An approved sign-up's user is
  recorded at once (unless `register false`), keyed on its `sub`, with its email, locale
  and `via` (the `via` attribute, when the resource has one) and, for
  `signup_data_attributes [:role]`, `role` from the invite's or sign-up link's `data`.

  Actions are called with the context `ash_authentication?: true`, so a policy can let them
  through:

  ```elixir
  bypass AshAuthentication.Checks.AshAuthenticationInteraction do
    authorize_if always()
  end
  ```
  """

  alias AshAuthentication.Strategy.AgentSpaces

  defstruct name: :agentspaces,
            provider: :agentspaces,
            resource: nil,
            sub_attribute: :portal_sub,
            email_attribute: nil,
            name_attribute: nil,
            locale_attribute: nil,
            via_attribute: nil,
            identity: nil,
            link_by_email?: false,
            register: :approved,
            sign_in_action_name: nil,
            register_action_name: nil,
            update_action_name: nil,
            approve_action_name: nil,
            approve_with: nil,
            signup_data_attributes: [],
            strategy_module: __MODULE__,
            __spark_metadata__: nil

  use AshAuthentication.Strategy.Custom, entity: AgentSpaces.Dsl.dsl()

  @type t :: %AgentSpaces{
          name: atom,
          provider: :agentspaces,
          resource: Ash.Resource.t(),
          sub_attribute: atom,
          email_attribute: atom | false,
          name_attribute: atom | false,
          locale_attribute: atom | false,
          via_attribute: atom | false,
          identity: atom,
          link_by_email?: boolean,
          register: :always | :approved | false,
          sign_in_action_name: atom,
          register_action_name: atom,
          update_action_name: atom,
          approve_action_name: atom,
          approve_with: {module, keyword} | nil,
          signup_data_attributes: [atom],
          strategy_module: module,
          __spark_metadata__: Spark.Dsl.Entity.spark_meta()
        }

  @doc false
  defdelegate dsl(), to: AgentSpaces.Dsl
  defdelegate transform(strategy, dsl_state), to: AgentSpaces.Transformer
end
