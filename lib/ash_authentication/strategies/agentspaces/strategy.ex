defimpl AshAuthentication.Strategy, for: AshAuthentication.Strategy.AgentSpaces do
  @moduledoc false

  alias AshAuthentication.Strategy.AgentSpaces

  def name(strategy), do: strategy.name
  def phases(_strategy), do: []
  def routes(_strategy), do: []
  def plug(_strategy, _phase, conn), do: conn
  def method_for_phase(_strategy, _phase), do: :get
  def actions(_strategy), do: [:sign_in, :approve_signup]

  def action(strategy, :sign_in, params, options),
    do: AgentSpaces.Actions.sign_in(strategy, params, options)

  def action(strategy, :approve_signup, params, options),
    do: AgentSpaces.Actions.approve_signup(strategy, params, options)

  def tokens_required?(_strategy), do: false
end
