defmodule AshAuthentication.Strategy.AgentSpaces.Dsl do
  @moduledoc false

  alias AshAuthentication.Strategy.AgentSpaces
  alias Spark.Dsl.Entity

  @doc false
  @spec dsl :: AshAuthentication.Strategy.Custom.entity()
  def dsl do
    %Entity{
      name: :agentspaces,
      describe: "Sign users in with the identity an AgentSpaces web portal's edge passes on.",
      args: [{:optional, :name, :agentspaces}],
      hide: [:name],
      target: AgentSpaces,
      examples: [
        """
        agentspaces do
          register :always
          link_by_email? true
        end
        """
      ],
      schema: [
        name: [
          type: :atom,
          doc: "Uniquely identifies the strategy.",
          required: true
        ],
        sub_attribute: [
          type: :atom,
          doc: "The attribute that holds the portal's `sub`, with an identity on it.",
          default: :portal_sub
        ],
        email_attribute: [
          type: {:or, [:atom, {:literal, false}]},
          doc:
            "The attribute the identity's email fills, or `false`. Defaults to `:email` when the resource has it."
        ],
        name_attribute: [
          type: {:or, [:atom, {:literal, false}]},
          doc:
            "The attribute the identity's name fills, or `false`. Defaults to `:name` when the resource has it."
        ],
        via_attribute: [
          type: {:or, [:atom, {:literal, false}]},
          doc:
            "The attribute an approved sign-up's `via` fills (how the person came: `agentspaces`, `password`, `invite`, ...), or `false`. Defaults to `:via` when the resource has it."
        ],
        locale_attribute: [
          type: {:or, [:atom, {:literal, false}]},
          doc:
            "The attribute the identity's locale fills, or `false`. Defaults to `:locale` when the resource has it."
        ],
        identity: [
          type: :atom,
          doc:
            "The identity on the `sub` attribute, for the upsert. Defaults to the resource's identity on that attribute alone."
        ],
        link_by_email?: [
          type: :boolean,
          doc:
            "Let a new `sub` take the user of its email when that user has no `sub` yet. A user linked to another `sub` is never relinked.",
          default: false
        ],
        register: [
          type: {:in, [:always, :approved, false]},
          doc:
            "Who gets a user record: `:always` anyone signed in, `:approved` only those the sign-up approval call approved, `false` only existing users.",
          default: :approved
        ],
        sign_in_action_name: [
          type: :atom,
          doc: "The sign-in action. Defaults to `sign_in_with_<name>`."
        ],
        register_action_name: [
          type: :atom,
          doc: "The create action for a new user. Defaults to `register_with_<name>`."
        ],
        update_action_name: [
          type: :atom,
          doc: "The update action for a changed or linked user. Defaults to `update_from_<name>`."
        ],
        approve_with: [
          type:
            {:spark_function_behaviour, Ash.Resource.Actions.Implementation,
             {Ash.Resource.Action.ImplementationFunction, 2}},
          doc:
            "The app's own sign-up rule, as an action's `run`: `fn input, context -> {:ok, Approval.approved()} end` or a module. The strategy makes the `approve_signup` action and its arguments around it (`input.arguments`: `sub`, `email`, `via`, `locale`, `data`, `invite`, `signup_link`)."
        ],
        approve_action_name: [
          type: :atom,
          doc:
            "The generic action that answers the sign-up approval call. Defaults to `approve_signup`; when the resource defines it, it is the app's own rule."
        ],
        signup_data_attributes: [
          type: {:list, :atom},
          doc:
            "Attributes an approved sign-up fills from its invite's or sign-up link's `data`, by key (`[:role]` takes `data.role`).",
          default: []
        ]
      ]
    }
  end
end
