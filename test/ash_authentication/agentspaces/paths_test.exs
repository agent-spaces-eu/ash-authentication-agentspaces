defmodule AshAuthentication.AgentSpaces.PathsTest do
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias AshAuthentication.AgentSpaces.{Components, Paths}

  doctest AshAuthentication.AgentSpaces.Paths

  test "the portal's paths" do
    assert Paths.sign_in() == "/_portal/start"
    assert Paths.sign_in("/a b") == "/_portal/start?return_to=/a%20b"
    assert Paths.sign_out() == "/_portal/sign-out"
    assert Paths.account() == "/_portal/account"
    assert Paths.refresh() == "/_portal/refresh"
  end

  test "the sign-out form posts to the portal with return_to" do
    html = render_component(&Components.sign_out/1, return_to: "/orders", class: "btn", id: "out")
    form = LazyHTML.from_fragment(html)

    assert [{"post", "/_portal/sign-out", "out"}] =
             form
             |> LazyHTML.query("form")
             |> Enum.map(fn f ->
               [method] = LazyHTML.attribute(f, "method")
               [action] = LazyHTML.attribute(f, "action")
               [id] = LazyHTML.attribute(f, "id")
               {method, action, id}
             end)

    assert LazyHTML.attribute(LazyHTML.query(form, "input[name=return_to]"), "value") == [
             "/orders"
           ]

    assert LazyHTML.attribute(LazyHTML.query(form, "button"), "class") == ["btn"]
    assert LazyHTML.text(LazyHTML.query(form, "button")) =~ "Sign out"
    refute html =~ "_csrf_token"
  end

  test "the sign-out button takes its own text" do
    html =
      render_component(fn assigns ->
        ~H"""
        <Components.sign_out>Leave</Components.sign_out>
        """
      end)

    assert html =~ "Leave"
    refute html =~ "Sign out"
    assert html =~ ~s(value="/")
  end
end
