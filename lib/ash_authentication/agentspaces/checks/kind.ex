defmodule AshAuthentication.AgentSpaces.Checks.Kind do
  @moduledoc """
  A policy check: the actor was signed in by the portal with one of the given kinds.

  ```elixir
  policy action_type(:destroy) do
    authorize_if {AshAuthentication.AgentSpaces.Checks.Kind, kinds: [:session]}
  end
  ```

  An actor without a portal identity (none, or one not signed in by this package) never
  matches.
  """

  use Ash.Policy.SimpleCheck

  alias AshAuthentication.AgentSpaces

  @impl true
  def describe(opts), do: "the actor's portal identity is of kind #{inspect(kinds(opts))}"

  @impl true
  def match?(actor, _context, opts) do
    case AgentSpaces.identity(actor) do
      %AgentSpaces.Identity{kind: kind} -> kind in kinds(opts)
      nil -> false
    end
  end

  defp kinds(opts), do: opts |> Keyword.fetch!(:kinds) |> List.wrap()
end
