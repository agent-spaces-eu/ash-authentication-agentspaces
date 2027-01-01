# Getting started

This guide takes a Phoenix app with Ash to signed-in users behind an
[AgentSpaces web portal](https://docs.agent-spaces.eu/building-blocks/web-portals/): the
installer, what it changes, and running the app behind the portal.

## A new app

```bash
mix archive.install hex igniter_new
mix igniter.new my_app --with phx.new \
  --install ash,ash_postgres,ash_phoenix,ash_authentication_agentspaces
cd my_app
mix ash.setup
mix test
```

## An existing app

```bash
mix igniter.install ash_authentication_agentspaces
mix ash.codegen add_agentspaces_auth   # when the installer didn't run it
mix ash.migrate
```

The options: `--accounts MyApp.Accounts` (the domain) and `--user MyApp.Accounts.User`
(the user resource). An existing resource gets the strategy and whichever of the
attributes it lacks; its `portal_sub` may be `nil`, so that its users without one stay
valid until they next sign in (or are linked by email, `link_by_email? true`).

## What the installer changes

Each step only when it isn't there yet, so running it twice changes nothing.

| Where | What |
|---|---|
| the user resource | `extensions: [AshAuthentication, AshAuthentication.Strategy.AgentSpaces]`, the `agentspaces` strategy with `register :always`, the attributes `portal_sub`, `email` (`:ci_string`), `name` and `locale`, the identities `unique_portal_sub` and `unique_email`; a new resource also gets its domain |
| the repo | the `citext` extension, for the email |
| `priv/repo/migrations` | the migration (`ash.codegen add_agentspaces_auth`) |
| the router | `plug AshAuthentication.AgentSpaces.Plug, resource: User` in `:browser`, and `forward` of the sign-up approval call to `AshAuthentication.AgentSpaces.SignupPlug` |
| the endpoint | `:x_headers` in the LiveView socket's `connect_info`, and `plug AshAuthentication.AgentSpaces.DevEdge` among the code-reloading plugs |
| the web module | `on_mount {AshAuthentication.AgentSpaces.LiveSession, resource: User}` in `live_view`: every LiveView signs in from its own socket; `use AshAuthentication.AgentSpaces.LiveComponent` in `live_component`: a component's own events stop when the identity expires |
| `assets/js/app.js` | `reconnectOnExpiry(liveSocket)`, from the package's browser module |
| `config/dev.exs` | the identity the development stand-in passes on |
| `config/runtime.exs` | production listens on `127.0.0.1` |
| the application | `{AshAuthentication.AgentSpaces.LoopbackCheck, Endpoint}` after the endpoint: a warning at boot when it listens elsewhere |
| `test/support/conn_case.ex` | requests signed in as `test-user` (`put_identity/2`); `Phoenix.ConnTest.build_conn()` for one without |

A file shaped differently than `mix phx.new` writes it is left alone, with a notice of
what to add by hand.

## Who gets a user

`register :always` makes a user on the first request of anyone the portal lets in: the
portal decides who may sign in and sign up (`space portals sign-in`). For an app that
decides itself, set `register :approved`, have the portal ask the app (`space-env
web-portal attach --approve machine`), and give the strategy its rule with `approve_with`
(`AshAuthentication.AgentSpaces.Approval`). `register false` takes existing users only.

## In development

`mix phx.server` serves the app as the identity in `config/dev.exs`, without a portal:

```elixir
config :ash_authentication_agentspaces, AshAuthentication.AgentSpaces.DevEdge,
  identity: [sub: "dev-user", email: "dev@example.com", name: "Dev"]
```

Change it to try another user, or a `kind: :oauth` client with `scope: ["mcp"]`.

## In tests

```elixir
test "the dashboard greets the user", %{conn: conn} do
  conn = conn |> put_identity(sub: "ada", name: "Ada") |> get(~p"/")
  assert html_response(conn, 200) =~ "Ada"
end

test "anyone else is sent to sign in" do
  conn = get(Phoenix.ConnTest.build_conn(), ~p"/")
  assert redirected_to(conn) =~ "/_portal/start"
end
```

LiveViewTest's connected mount reads the same header from the conn.

## Behind the portal

On the machine, with the app's release:

```bash
space-env web-portal attach --port 4000   # prints the portal's address
```

and run the release with `PHX_HOST` set to that address (LiveView checks the socket's
origin against it), `PHX_SERVER=true` and `PORT=4000`. The installer made production
listen on `127.0.0.1`: the portal reaches it there, and nothing else can.

## A path dependency

The browser module is imported as `"ash_authentication_agentspaces"`, which esbuild finds
in `deps/` through `NODE_PATH`. A path dependency (`{:ash_authentication_agentspaces,
path: "..."}`) is not in `deps/`: add its parent directory to esbuild's `NODE_PATH` in
`config/config.exs`.
