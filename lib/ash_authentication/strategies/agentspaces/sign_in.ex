defmodule AshAuthentication.Strategy.AgentSpaces.SignIn do
  @moduledoc """
  The implementation of the `sign_in_with_agentspaces` action: find the user of the
  identity's `sub`, link one by email or make one as the strategy allows, and keep their
  email, name and locale up to date. One read in the common case, a write only when
  something changed.
  """

  use Ash.Resource.Actions.Implementation

  require Logger

  alias AshAuthentication.AgentSpaces.Identity
  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshAuthentication.Info

  @impl true
  def run(input, opts, context) do
    strategy = Info.strategy!(input.resource, Keyword.fetch!(opts, :strategy))
    %Identity{} = identity = input.arguments.identity
    opts = action_opts(context)

    with {:ok, user} <- find_or_create(strategy, identity, opts) do
      {:ok, Ash.Resource.put_metadata(user, :agentspaces_identity, identity)}
    end
  end

  # The caller's options (its shared context too: the only context `to_opts` passes on),
  # with the flag that lets a policy pass the strategy's own reads and writes.
  defp action_opts(context) do
    private = %{ash_authentication?: true}

    context
    |> Ash.Context.to_opts()
    |> Keyword.update(:context, %{private: private}, &Map.put(&1, :private, private))
  end

  @doc """
  Records the user of an approved sign-up: makes it (whatever `register` says), links it
  by email, or updates the one the `sub` has already (the approval call is repeated), with
  the `extra` attributes from the invite's or sign-up link's data. `opts` are the Ash
  options of its writes.
  """
  @spec record(AshAuthentication.Strategy.AgentSpaces.t(), Identity.t(), map, keyword) ::
          {:ok, Ash.Resource.Record.t()} | {:error, term}
  def record(strategy, identity, extra, opts),
    do: find_or_create(strategy, %{strategy | register: :always}, identity, extra, opts)

  defp find_or_create(strategy, identity, opts),
    do: find_or_create(strategy, strategy, identity, %{}, opts)

  # `register` is the strategy whose `register` decides; `extra` fills attributes beyond
  # the identity's.
  defp find_or_create(strategy, register, identity, extra, opts) do
    case get_by(strategy, strategy.sub_attribute, identity.sub, opts) do
      {:ok, nil} ->
        link_or_register(register, identity, extra, opts)

      {:ok, user} ->
        update(strategy, user, identity, Map.merge(fills(strategy, identity), extra), opts)

      {:error, error} ->
        {:error, error}
    end
  end

  defp link_or_register(
         %{link_by_email?: true} = strategy,
         %{email: email} = identity,
         extra,
         opts
       )
       when is_binary(email) do
    case get_by(strategy, strategy.email_attribute, email, opts) do
      {:ok, nil} ->
        register(strategy, identity, extra, opts)

      {:ok, user} ->
        case Map.fetch!(user, strategy.sub_attribute) do
          nil ->
            changes =
              strategy
              |> fills(identity)
              |> Map.merge(extra)
              |> Map.put(strategy.sub_attribute, identity.sub)

            update(strategy, user, identity, changes, opts)

          _other ->
            refuse(strategy, "the user of this email is linked to another portal account")
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp link_or_register(strategy, identity, extra, opts),
    do: register(strategy, identity, extra, opts)

  defp register(%{register: :always} = strategy, identity, extra, opts) do
    attributes =
      strategy
      |> fills(identity)
      |> Map.merge(extra)
      |> Map.put(strategy.sub_attribute, identity.sub)

    write(strategy, identity, attributes, &create(strategy, &1, opts))
  end

  defp register(strategy, _identity, _extra, _opts),
    do:
      refuse(
        strategy,
        "no user for this portal account, and registration is #{inspect(strategy.register)}"
      )

  defp update(strategy, user, identity, changes, opts) do
    changes =
      Map.reject(changes, fn {attribute, value} ->
        same?(Map.fetch!(user, attribute), value)
      end)

    if changes == %{} do
      {:ok, user}
    else
      write(strategy, identity, changes, fn changes ->
        if changes == %{}, do: {:ok, user}, else: do_update(strategy, user, changes, opts)
      end)
    end
  end

  # An email that another user has already fails on its identity: sign in anyway, with the
  # email this user had (logged, as it means two users share one address). Any other
  # failure refuses the sign-in.
  defp write(strategy, identity, changes, fun) do
    case fun.(changes) do
      {:ok, user} ->
        {:ok, user}

      {:error, error} ->
        error = Ash.Error.to_error_class(error)

        if is_map_key(changes, strategy.email_attribute) and
             email_taken?(error, strategy.email_attribute) do
          Logger.warning(
            "AshAuthentication.AgentSpaces: could not set the email of #{inspect(strategy.resource)} " <>
              "for portal user #{inspect(identity.sub)}, keeping the old one: " <>
              Exception.message(error)
          )

          fun.(Map.delete(changes, strategy.email_attribute))
        else
          {:error, error}
        end
    end
  end

  # A unique index on the email (ash_postgres), or Ash's own check of an identity.
  defp email_taken?(error, email_attribute) do
    Enum.any?(error.errors, fn error ->
      is_struct(error, Ash.Error.Changes.InvalidAttribute) and error.field == email_attribute and
        (error.private_vars[:constraint_type] == :unique or
           error.message == "has already been taken")
    end)
  end

  defp create(strategy, attributes, opts) do
    strategy.resource
    |> Ash.Changeset.for_create(strategy.register_action_name, attributes, opts)
    |> Ash.create()
  end

  defp do_update(strategy, user, changes, opts) do
    user
    |> Ash.Changeset.for_update(strategy.update_action_name, changes, opts)
    |> Ash.update()
  end

  defp get_by(strategy, attribute, value, opts) do
    strategy.resource
    |> Ash.Query.new()
    |> Ash.Query.do_filter(%{attribute => value})
    |> Ash.Query.limit(2)
    |> Ash.read(opts)
    |> case do
      {:ok, []} -> {:ok, nil}
      {:ok, [user]} -> {:ok, user}
      {:ok, [_, _]} -> refuse(strategy, "more than one user for #{inspect(attribute)}")
      {:error, error} -> {:error, error}
    end
  end

  # The identity's email, name and locale, for the attributes the strategy fills; absent
  # values never overwrite what the user has.
  defp fills(strategy, identity) do
    [
      {strategy.email_attribute, identity.email},
      {strategy.name_attribute, identity.name},
      {strategy.locale_attribute, identity.locale}
    ]
    |> Enum.filter(fn {attribute, value} -> attribute && is_binary(value) end)
    |> Map.new()
  end

  defp same?(nil, _value), do: false
  defp same?(current, value), do: to_string(current) == to_string(value)

  defp refuse(strategy, message) do
    {:error,
     AuthenticationFailed.exception(
       strategy: strategy,
       caused_by: %{module: __MODULE__, strategy: strategy, action: :sign_in, message: message}
     )}
  end
end
