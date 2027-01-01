# AshAuthentication.AgentSpaces

An [`ash_authentication`](https://hexdocs.pm/ash_authentication) strategy for Elixir apps
behind an [AgentSpaces web portal](https://docs.agent-spaces.eu/building-blocks/web-portals/).

A web portal's edge signs people in (password, magic link, Google, Microsoft, AgentSpaces,
two-factor) and passes who they are on to your app in the `x-agentspaces-identity`
header. This package makes that identity your app's user and Ash actor: users keyed on
the portal's `sub`, their email, name and locale kept up to date, and `current_user` set
in your router pipeline. There is no sign-in page, password, token or session in your
app: the edge has done all of that.

## Installation

In a Phoenix app with Ash, the installer sets everything below up:

```bash
mix igniter.install ash_authentication_agentspaces
```

[Getting started](guides/getting-started.md) lists what it changes. By hand:

```elixir
def deps do
  [
    {:ash_authentication_agentspaces, "~> 0.1"}
  ]
end
```

## The user resource

```elixir
defmodule MyApp.Accounts.User do
  use Ash.Resource,
    domain: MyApp.Accounts,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]

  authentication do
    strategies do
      agentspaces do
        # Anyone the portal signs in gets a user on their first request.
        register :always
      end
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :portal_sub, :string, allow_nil?: false, public?: true
    attribute :email, :ci_string, public?: true
    attribute :name, :string, public?: true
    attribute :locale, :string, public?: true
  end

  identities do
    identity :unique_portal_sub, [:portal_sub]
    identity :unique_email, [:email]
  end
end
```

The strategy adds the action `sign_in_with_agentspaces`: one read per request, and a
write only for a new user or a changed email, name or locale. Its options:

| Option | Default | |
|---|---|---|
| `sub_attribute` | `:portal_sub` | the attribute for the portal's `sub`, with an identity on it alone |
| `email_attribute`, `name_attribute`, `locale_attribute` | `:email`, `:name`, `:locale` when the resource has them | what the identity fills in; `false` for none |
| `via_attribute` | `:via` when the resource has it | what an approved sign-up's `via` fills (`agentspaces`, `password`, `invite`, ...); `false` for none |
| `register` | `:approved` | `:always`: anyone gets a user; `:approved`: only people the sign-up approval call approved; `false`: only existing users |
| `link_by_email?` | `false` | a new `sub` takes the user of its email when that user has no `sub` yet; never relinks |
| `signup_data_attributes` | `[]` | attributes an approved sign-up fills from its invite's or sign-up link's `data` |
| `approve_with` | | the app's own sign-up rule, as an action's `run` (below) |
| `approve_action_name` | `:approve_signup` | the action that answers the sign-up approval call |

## The router

```elixir
pipeline :browser do
  # ...
  plug AshAuthentication.AgentSpaces.Plug, resource: MyApp.Accounts.User
end

pipeline :api do
  plug AshAuthentication.AgentSpaces.Plug,
    resource: MyApp.Accounts.User,
    on_missing: :unauthorized
end
```

`conn.assigns.current_user` is the user and the Ash actor is set. Requests of kind
`service` (the auth service's sign-up approval call) never pass; `kinds: [:oauth]`
restricts a pipeline further, for an MCP endpoint. A portal with anonymous access takes
`allow_anonymous?: true`: visitors without an account pass with no user and no actor.

`scopes: ["mcp"]` requires those scopes of an OAuth client. In policies,
`{AshAuthentication.AgentSpaces.Checks.Kind, kinds: [:session]}` and
`{AshAuthentication.AgentSpaces.Checks.Scope, scope: "mcp"}` check the actor's identity.

## LiveView

The edge checks the identity when the LiveView socket connects, and not after. The
`on_mount` hook signs the user in from the socket's own upgrade, and ends the socket when
the identity expires, so the browser reconnects through the edge:

```elixir
# the endpoint
socket "/live", Phoenix.LiveView.Socket,
  websocket: [connect_info: [:x_headers, session: @session_options]]

# the router
live_session :signed_in,
  on_mount: [{AshAuthentication.AgentSpaces.LiveSession, resource: MyApp.Accounts.User}] do
  live "/", DashboardLive
end
```

```js
// assets/js/app.js
import {reconnectOnExpiry, portalFetch} from "ash_authentication_agentspaces"
reconnectOnExpiry(liveSocket)
```

From the expiry on, the socket takes none of the page's events. A stateful component's own
events (`phx-target={@myself}`) go past the LiveView's hooks: they stop too in a component
that uses `AshAuthentication.AgentSpaces.LiveComponent`, as the installer sets up in the web
module's `live_component`:

```elixir
def live_component do
  quote do
    use Phoenix.LiveComponent
    use AshAuthentication.AgentSpaces.LiveComponent
  end
end
```

`portalFetch` is `fetch` for the app's own API: on a `401` it refreshes the portal
session and retries once.

## Sign-up approval

When the portal asks the app to approve a sign-up (an invite, a sign-up link, or a portal
whose sign-ups the machine approves), the user resource's `approve_signup` action decides.
The strategy's default approves members of the organization signing in with AgentSpaces
and anyone with an invite or a sign-up link of the app. Another rule is `approve_with`:
the strategy makes the action and its arguments (`sub`, `email`, `via`, `locale`, `data`,
`invite`, `signup_link`) around it.

```elixir
agentspaces do
  approve_with fn %{arguments: args}, _context ->
    if args[:email] in MyApp.admin_emails(),
      do: {:ok, AshAuthentication.AgentSpaces.Approval.approved()},
      else: {:ok, AshAuthentication.AgentSpaces.Approval.refused("This app is for its admins.")}
  end
end
```

A module implementing `Ash.Resource.Actions.Implementation` works too, and so does an
`approve_signup` action of the resource's own (not both). An approved sign-up's user is
recorded at once, with its email and `via`: the only time the app learns them otherwise.

```elixir
# the router, outside the signed-in pipelines
forward AshAuthentication.AgentSpaces.SignupPlug.path(),
        AshAuthentication.AgentSpaces.SignupPlug,
        resource: MyApp.Accounts.User
```

## The portal's paths

`AshAuthentication.AgentSpaces.Paths` has the sign-in, sign-out, account and refresh
paths; `AshAuthentication.AgentSpaces.Components.sign_out/1` signs out in one click:

```heex
<AshAuthentication.AgentSpaces.Components.sign_out return_to={~p"/"} />
<a href={AshAuthentication.AgentSpaces.Paths.account()}>Account</a>
```

## Safety

The header can be trusted only because the edge is the only way into the service: listen
on `127.0.0.1`. `{AshAuthentication.AgentSpaces.LoopbackCheck, MyAppWeb.Endpoint}`, a child
after the endpoint in the application's supervisor, warns at boot when the endpoint listens
on anything else (`AshAuthentication.AgentSpaces.warn_unless_loopback/1`).

## Development

`AshAuthentication.AgentSpaces.DevEdge` stands in for the edge on a laptop: it replaces
any identity header with one from `config/dev.exs`, for requests and LiveView sockets
alike. It refuses to run in a release, beyond loopback, or for a request from elsewhere.

```elixir
# config/dev.exs
config :ash_authentication_agentspaces, AshAuthentication.AgentSpaces.DevEdge,
  identity: [sub: "dev-user", email: "dev@example.com", name: "Dev"]

# the endpoint, before the router
if code_reloading?, do: plug(AshAuthentication.AgentSpaces.DevEdge)
```

## Tests

```elixir
import AshAuthentication.AgentSpaces.Test

conn = conn |> put_identity(sub: "user-1", email: "ada@example.com") |> get(~p"/")

# LiveViewTest's connected mount reads the same header from the conn
{:ok, view, _html} = conn |> put_identity(sub: "user-1") |> live(~p"/")
```

## Links

- [Web portals](https://docs.agent-spaces.eu/building-blocks/web-portals/), and
  [your service behind a portal](https://docs.agent-spaces.eu/building-blocks/web-portals/service/):
  the identity header and its fields
- Source: `sdk/ash_authentication_agentspaces` in the AgentSpaces repository
