defmodule AshAuthentication.AgentSpaces.Checks.Scope do
  @moduledoc """
  A policy check: the actor's portal identity carries a scope (an OAuth client's `mcp` or
  `api`; a developer key's `read_write` or `read_only`).

  ```elixir
  policy action_type(:update) do
    authorize_if {AshAuthentication.AgentSpaces.Checks.Kind, kinds: [:session]}
    authorize_if {AshAuthentication.AgentSpaces.Checks.Scope, scope: "api"}
  end
  ```

  A session carries no scope: combine it with `AshAuthentication.AgentSpaces.Checks.Kind`
  as above to let browsers through too.
  """

  use Ash.Policy.SimpleCheck

  alias AshAuthentication.AgentSpaces

  @impl true
  def describe(opts), do: "the actor's portal identity has scope #{inspect(opts[:scope])}"

  @impl true
  def match?(actor, _context, opts) do
    scope = Keyword.fetch!(opts, :scope)

    case AgentSpaces.identity(actor) do
      %AgentSpaces.Identity{scope: scopes} -> scope in scopes
      nil -> false
    end
  end
end
