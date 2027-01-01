# Changelog

## 0.1.3

- `AshAuthentication.AgentSpaces.LiveComponent`: from the identity's `exp` on, a stateful
  component's own events (`phx-target={@myself}`) stop too, like the LiveView's. The
  installer adds it to the web module's `live_component`.
- The installer adds only the `reconnectOnExpiry(liveSocket)` call when `app.js` imports
  `reconnectOnExpiry` already, instead of a second import of it.

## 0.1.2

- `LiveSession`: the page load applies the live session's own `kinds` and
  `allow_anonymous?` to the user the pipeline's plug signed in.
- `LiveSession`: from the identity's `exp` on, the socket takes no more of the page's
  events, also while it waits `:grace` for the page to reconnect.
- Sign-in: the strategy's reads and writes keep the caller's shared context.
- Sign-in: only an email another user has already is skipped; any other refused write
  refuses the sign-in.
- Sign-up approval: the invite's and sign-up link's data with atom keys, as with string
  keys.
- The installer makes the user resource in the `--accounts` domain; checks the endpoint's
  own listener in `config/runtime.exs` (another listener on loopback no longer counts);
  adds the `app.js` import after the whole last import, also one over several lines; and
  adds `reconnectOnExpiry` also when `app.js` imports something else of the package.

## 0.1.1

- `approve_with`: an app's own sign-up rule is the strategy's option, the action's `run`;
  the strategy makes the `approve_signup` action and its arguments around it.
- `via_attribute` (`:via` when the resource has it): an approved sign-up records how the
  person came (`agentspaces`, `password`, `invite`, ...).

## 0.1.0

- The `agentspaces` strategy (`AshAuthentication.Strategy.AgentSpaces`): users keyed on the
  portal's `sub`, their email, name and locale filled in, linking by email, and `register`.
- `AshAuthentication.AgentSpaces.Plug`, the router plug: `current_user` and the Ash actor
  from the identity header, `kinds:`, `service` refused, anonymous visitors.
- `AshAuthentication.AgentSpaces.Identity`, the decoded header (version 1).
- `AshAuthentication.AgentSpaces.Test`, test helpers for `Plug.Test` and `Phoenix.ConnTest`.
- `AshAuthentication.AgentSpaces.LiveSession`, the LiveView `on_mount` hook: the user from
  the socket's own upgrade, the socket ended at the identity's `exp`; the browser module's
  `reconnectOnExpiry` and `portalFetch`.
- Sign-up approval: `AshAuthentication.AgentSpaces.SignupPlug`, the `approve_signup`
  action and its default, `AshAuthentication.AgentSpaces.Approval`, the approved user
  recorded with `signup_data_attributes`.
- Policy checks `AshAuthentication.AgentSpaces.Checks.Kind` and `.Scope`; the plug's
  `scopes:`.
- `AshAuthentication.AgentSpaces.Paths` and the sign-out component.
- `AshAuthentication.AgentSpaces.DevEdge`, the development stand-in for the edge, and
  `warn_unless_loopback/1`.
- The installer, `mix ash_authentication_agentspaces.install` (`mix igniter.install
  ash_authentication_agentspaces`), and `AshAuthentication.AgentSpaces.LoopbackCheck`, the
  boot warning as a child of the application.
- The guide, Getting started.
