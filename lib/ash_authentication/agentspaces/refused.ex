defmodule AshAuthentication.AgentSpaces.Refused do
  @moduledoc """
  Raised by `AshAuthentication.AgentSpaces.LiveSession` when it refuses a LiveView's
  identity: `plug_status` makes Phoenix answer the page with `403` (a kind the live
  session doesn't take, a user without access) or `503` (the database failed).
  """
  defexception message: "refused", plug_status: 403
end
