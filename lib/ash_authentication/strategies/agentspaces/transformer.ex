defmodule AshAuthentication.Strategy.AgentSpaces.Transformer do
  @moduledoc false

  alias Ash.Resource
  alias AshAuthentication.AgentSpaces.{Approval, Identity}
  alias AshAuthentication.Strategy.AgentSpaces
  alias Spark.Dsl.Transformer
  alias Spark.Error.DslError
  import AshAuthentication.Strategy.Custom.Helpers
  import AshAuthentication.Utils, only: [maybe_build_action: 3]
  import AshAuthentication.Validations, only: [find_attribute: 2, persisted_option: 2]

  @fills [
    email_attribute: :email,
    name_attribute: :name,
    locale_attribute: :locale,
    via_attribute: :via
  ]

  @doc false
  @spec transform(AgentSpaces.t(), map) :: {:ok, map} | {:error, Exception.t()}
  # sobelow_skip ["DOS.BinToAtom"]
  def transform(strategy, dsl_state) do
    with {:ok, resource} <- persisted_option(dsl_state, :module),
         {:ok, _} <- find_attribute(dsl_state, strategy.sub_attribute),
         {:ok, strategy} <- resolve_fills(strategy, dsl_state),
         {:ok, strategy} <- resolve_identity(strategy, dsl_state, resource),
         :ok <- validate_link_by_email(strategy, resource),
         :ok <- validate_approve_with(strategy, dsl_state, resource),
         :ok <- validate_signup_data(strategy, dsl_state) do
      strategy = %{
        strategy
        | resource: resource,
          sign_in_action_name: strategy.sign_in_action_name || :"sign_in_with_#{strategy.name}",
          register_action_name:
            strategy.register_action_name || :"register_with_#{strategy.name}",
          update_action_name: strategy.update_action_name || :"update_from_#{strategy.name}",
          approve_action_name: strategy.approve_action_name || :approve_signup
      }

      with {:ok, dsl_state} <-
             maybe_build_action(
               dsl_state,
               strategy.sign_in_action_name,
               &build_sign_in_action(&1, strategy, resource)
             ),
           {:ok, dsl_state} <-
             maybe_build_action(dsl_state, strategy.register_action_name, fn _ ->
               build_register_action(strategy)
             end),
           {:ok, dsl_state} <-
             maybe_build_action(dsl_state, strategy.update_action_name, fn _ ->
               build_update_action(strategy)
             end),
           {:ok, dsl_state} <-
             maybe_build_action(dsl_state, strategy.approve_action_name, fn _ ->
               build_approve_action(strategy)
             end) do
        dsl_state =
          [
            strategy.sign_in_action_name,
            strategy.register_action_name,
            strategy.update_action_name,
            strategy.approve_action_name
          ]
          |> register_strategy_actions(dsl_state, strategy)
          |> put_strategy(strategy)

        {:ok, dsl_state}
      end
    end
  end

  # An attribute named explicitly must exist; the default fills only when the resource has it.
  defp resolve_fills(strategy, dsl_state) do
    Enum.reduce_while(@fills, {:ok, strategy}, fn {field, default}, {:ok, strategy} ->
      case Map.fetch!(strategy, field) do
        nil ->
          value = if Resource.Info.attribute(dsl_state, default), do: default, else: false
          {:cont, {:ok, Map.put(strategy, field, value)}}

        false ->
          {:cont, {:ok, strategy}}

        name ->
          case find_attribute(dsl_state, name) do
            {:ok, _} -> {:cont, {:ok, strategy}}
            {:error, error} -> {:halt, {:error, error}}
          end
      end
    end)
  end

  defp resolve_identity(strategy, dsl_state, resource) do
    identities = Resource.Info.identities(dsl_state)

    found =
      case strategy.identity do
        nil -> Enum.find(identities, &(&1.keys == [strategy.sub_attribute]))
        name -> Enum.find(identities, &(&1.name == name and &1.keys == [strategy.sub_attribute]))
      end

    case found do
      nil ->
        {:error,
         DslError.exception(
           module: resource,
           path: [:identities],
           message:
             "The resource `#{inspect(resource)}` needs an identity on `#{inspect(strategy.sub_attribute)}` alone for the `#{inspect(strategy.name)}` strategy" <>
               if(strategy.identity, do: " (named `#{inspect(strategy.identity)}`)", else: "")
         )}

      identity ->
        {:ok, %{strategy | identity: identity.name}}
    end
  end

  defp validate_link_by_email(
         %{link_by_email?: true, email_attribute: false} = strategy,
         resource
       ) do
    {:error,
     DslError.exception(
       module: resource,
       path: [:authentication, :strategies, strategy.name, :link_by_email?],
       message: "`link_by_email? true` needs an email attribute (`email_attribute`)"
     )}
  end

  defp validate_link_by_email(_strategy, _resource), do: :ok

  # approve_with makes the approval action: a resource that defines it as well has two rules.
  defp validate_approve_with(%{approve_with: nil}, _dsl_state, _resource), do: :ok

  defp validate_approve_with(strategy, dsl_state, resource) do
    name = strategy.approve_action_name || :approve_signup

    if Resource.Info.action(dsl_state, name) do
      {:error,
       DslError.exception(
         module: resource,
         path: [:authentication, :strategies, strategy.name, :approve_with],
         message:
           "`approve_with` makes the `#{inspect(name)}` action, which the resource defines as well: keep one of the two"
       )}
    else
      :ok
    end
  end

  defp validate_signup_data(strategy, dsl_state) do
    Enum.reduce_while(strategy.signup_data_attributes, :ok, fn name, :ok ->
      case find_attribute(dsl_state, name) do
        {:ok, _} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp attributes(strategy) do
    [
      strategy.sub_attribute
      | for({field, _} <- @fills, name = Map.fetch!(strategy, field), do: name)
    ] ++ strategy.signup_data_attributes
  end

  defp build_sign_in_action(_dsl_state, strategy, resource) do
    Transformer.build_entity(Resource.Dsl, [:actions], :action,
      name: strategy.sign_in_action_name,
      returns: :struct,
      constraints: [instance_of: resource],
      run: {AgentSpaces.SignIn, strategy: strategy.name},
      arguments: [
        Transformer.build_entity!(Resource.Dsl, [:actions, :action], :argument,
          name: :identity,
          type: :struct,
          constraints: [instance_of: Identity],
          allow_nil?: false,
          description: "The identity the portal's edge passed on."
        )
      ],
      description: "Sign a user in with the identity a web portal's edge passed on."
    )
  end

  defp build_register_action(strategy) do
    Transformer.build_entity(Resource.Dsl, [:actions], :create,
      name: strategy.register_action_name,
      accept: attributes(strategy),
      upsert?: true,
      upsert_identity: strategy.identity,
      description: "Make the user of a portal's `sub` on their first request."
    )
  end

  defp build_approve_action(strategy) do
    Transformer.build_entity(Resource.Dsl, [:actions], :action,
      name: strategy.approve_action_name,
      returns: :struct,
      constraints: [instance_of: Approval],
      run: strategy.approve_with || {AgentSpaces.ApproveSignup, strategy: strategy.name},
      arguments: approve_arguments(),
      description:
        if(strategy.approve_with,
          do: "Answer a web portal's sign-up approval call with the app's rule (`approve_with`).",
          else:
            "Answer a web portal's sign-up approval call: approve members signing in with AgentSpaces, and invites and sign-up links of the app."
        )
    )
  end

  @doc false
  # The arguments of the approval action, for an app that writes its own.
  def approve_arguments do
    [
      {:sub, :string, false, "The `sub` the account will get."},
      {:email, :string, true, "The account's email, trimmed and lowercased."},
      {:via, :string, true,
       "How the account comes: `password`, `magic_link`, `google`, `microsoft`, `agentspaces` or `invite`."},
      {:locale, :string, true, "The language the sign-up page spoke."},
      {:data, :map, true, "The `data` of the invite or sign-up link, when there is one."},
      {:invite, :map, true, "The invite (`id`, `email`, `data`), when there is one."},
      {:signup_link, :map, true, "The sign-up link (`id`, `data`), when there is one."}
    ]
    |> Enum.map(fn {name, type, allow_nil?, description} ->
      Transformer.build_entity!(Resource.Dsl, [:actions, :action], :argument,
        name: name,
        type: type,
        allow_nil?: allow_nil?,
        description: description
      )
    end)
  end

  defp build_update_action(strategy) do
    Transformer.build_entity(Resource.Dsl, [:actions], :update,
      name: strategy.update_action_name,
      accept: attributes(strategy),
      description: "Update a user from the identity a web portal's edge passed on."
    )
  end
end
