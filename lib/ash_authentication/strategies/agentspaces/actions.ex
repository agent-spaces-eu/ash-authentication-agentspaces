defmodule AshAuthentication.Strategy.AgentSpaces.Actions do
  @moduledoc false

  alias AshAuthentication.AgentSpaces.{Approval, Identity}
  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshAuthentication.Strategy.AgentSpaces

  @doc """
  Signs the user of an identity in through the strategy's sign-in action.
  """
  @spec sign_in(AgentSpaces.t(), map, keyword) ::
          {:ok, Ash.Resource.Record.t()} | {:error, AuthenticationFailed.t()}
  def sign_in(strategy, params, options) do
    identity = Map.get(params, :identity) || Map.get(params, "identity")
    options = options(strategy, options)

    with %Identity{} <- identity,
         {:ok, user} <-
           strategy.resource
           |> Ash.ActionInput.for_action(
             strategy.sign_in_action_name,
             %{identity: identity},
             options
           )
           |> Ash.run_action() do
      {:ok, user}
    else
      {:error, error} ->
        {:error, failed(strategy, unwrap(error))}

      _ ->
        {:error,
         AuthenticationFailed.exception(
           strategy: strategy,
           caused_by: %{
             module: __MODULE__,
             strategy: strategy,
             action: :sign_in,
             message: "no identity given"
           }
         )}
    end
  end

  @doc """
  Answers a sign-up approval call: runs the resource's approval action and, when it
  approves (and `register` is not `false`), records the user with the invite's or sign-up
  link's data. `params` is the call's body, with string or atom keys.
  """
  @spec approve_signup(AgentSpaces.t(), map, keyword) ::
          {:ok, Approval.t()} | {:error, Exception.t()}
  def approve_signup(strategy, params, options) do
    options = options(strategy, options)
    params = Map.new(params, fn {key, value} -> {to_string(key), value} end)
    data = signup_data(params)

    arguments =
      params
      |> Map.take(~w(sub email via locale invite signup_link))
      |> Map.put("data", data)
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    with {:ok, %Approval{} = approval} <-
           strategy.resource
           |> Ash.ActionInput.for_action(strategy.approve_action_name, arguments, options)
           |> Ash.run_action(),
         :ok <- maybe_record(strategy, approval, params, data, options) do
      {:ok, approval}
    else
      {:ok, other} ->
        {:error,
         ArgumentError.exception(
           "#{inspect(strategy.approve_action_name)} must return an " <>
             "AshAuthentication.AgentSpaces.Approval, got: #{inspect(other)}"
         )}

      {:error, error} ->
        {:error, Ash.Error.to_error_class(error)}
    end
  end

  # The invite's or sign-up link's data, its keys strings whether the body had atom or
  # string keys (the JSON body has strings, a direct call may have atoms).
  defp signup_data(params) do
    Enum.find_value(["invite", "signup_link"], fn key ->
      with %{} = wrapper <- params[key],
           %{} = data <- Map.get(wrapper, "data", Map.get(wrapper, :data)) do
        string_keys(data)
      else
        _ -> nil
      end
    end)
  end

  defp string_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp maybe_record(%{register: false}, _approval, _params, _data, _options), do: :ok

  defp maybe_record(strategy, %Approval{status: :approved}, params, data, options) do
    identity = %Identity{
      sub: params["sub"],
      kind: :service,
      email: params["email"],
      locale: params["locale"]
    }

    extra =
      for attribute <- strategy.signup_data_attributes,
          is_map(data) and Map.has_key?(data, to_string(attribute)),
          into: %{},
          do: {attribute, Map.fetch!(data, to_string(attribute))}

    extra =
      if strategy.via_attribute && is_binary(params["via"]),
        do: Map.put_new(extra, strategy.via_attribute, params["via"]),
        else: extra

    ash_options = Keyword.take(options, [:domain, :tenant, :context, :actor, :authorize?])

    case AgentSpaces.SignIn.record(strategy, identity, extra, ash_options) do
      {:ok, _user} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp maybe_record(_strategy, _approval, _params, _data, _options), do: :ok

  defp options(strategy, options) do
    options
    |> Keyword.put_new_lazy(:domain, fn -> AshAuthentication.Info.domain!(strategy.resource) end)
    |> Keyword.update(:context, %{private: %{ash_authentication?: true}}, fn context ->
      context = context || %{}
      private = context |> Map.get(:private, %{}) |> Map.put(:ash_authentication?, true)
      Map.put(context, :private, private)
    end)
  end

  # Ash wraps a strategy's refusal in its error classes: hand back the refusal itself.
  defp unwrap(%{errors: [%AuthenticationFailed{} = error]}), do: error
  defp unwrap(error), do: error

  defp failed(_strategy, %AuthenticationFailed{} = error), do: error

  defp failed(strategy, error),
    do: AuthenticationFailed.exception(strategy: strategy, caused_by: error)
end
