// ash_authentication_agentspaces: the browser's side of an app behind an AgentSpaces web
// portal. https://docs.agent-spaces.eu/building-blocks/web-portals/sessions/

const REFRESH = "/_portal/refresh"

let refreshing = null

// Refreshes the portal session once, however many callers ask at the same time.
// Resolves to true when refreshed, false when the session is gone.
export function refreshSession() {
  if (!refreshing) {
    refreshing = fetch(REFRESH, {method: "POST", credentials: "same-origin"})
      .then(r => r.ok, () => false)
      .finally(() => { refreshing = null })
  }
  return refreshing
}

// fetch for the app's own API: on a 401 it refreshes the session and retries once; when
// the session is gone it reloads the page, which signs the user in again.
export async function portalFetch(url, opts = {}) {
  let r = await fetch(url, {credentials: "same-origin", ...opts})
  if (r.status === 401) {
    if (!(await refreshSession())) { window.location.reload(); return r }
    r = await fetch(url, {credentials: "same-origin", ...opts})
  }
  return r
}

// A LiveView's identity expires (AshAuthentication.AgentSpaces.LiveSession pushes
// "agentspaces:expired"): refresh the session and reconnect the socket through the edge,
// which passes a fresh identity on. When the session is gone, reload the page.
export function reconnectOnExpiry(liveSocket) {
  window.addEventListener("phx:agentspaces:expired", async () => {
    if (await refreshSession()) {
      liveSocket.disconnect(() => liveSocket.connect())
    } else {
      window.location.reload()
    }
  })
}
