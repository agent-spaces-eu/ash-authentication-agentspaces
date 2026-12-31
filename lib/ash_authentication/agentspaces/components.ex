if Code.ensure_loaded?(Phoenix.Component) do
  defmodule AshAuthentication.AgentSpaces.Components do
    @moduledoc """
    Components for the portal's own paths (`AshAuthentication.AgentSpaces.Paths`).

    ```heex
    <AshAuthentication.AgentSpaces.Components.sign_out return_to={~p"/"} class="btn" />
    <a href={AshAuthentication.AgentSpaces.Paths.account()}>Account</a>
    ```
    """

    use Phoenix.Component

    alias AshAuthentication.AgentSpaces.Paths

    @doc """
    Signs out in one click: a form that posts to the portal's sign-out, which comes back
    to `return_to` after the next sign-in. The `POST` needs no CSRF token: the edge takes
    it only from the portal's own address.
    """
    attr(:return_to, :string, default: "/", doc: "a path on the app's address")
    attr(:class, :any, default: nil, doc: "the button's class")
    attr(:rest, :global, doc: "attributes of the form")
    slot(:inner_block, doc: "the button's text; `Sign out` without one")

    def sign_out(assigns) do
      ~H"""
      <form method="post" action={Paths.sign_out()} {@rest}>
        <input type="hidden" name="return_to" value={@return_to} />
        <button type="submit" class={@class}>
          <%= if @inner_block == [] do %>Sign out<% else %>{render_slot(@inner_block)}<% end %>
        </button>
      </form>
      """
    end
  end
end
