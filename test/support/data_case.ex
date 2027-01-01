defmodule AshAuthentication.AgentSpaces.DataCase do
  @moduledoc false
  use ExUnit.CaseTemplate

  using do
    quote do
      import AshAuthentication.AgentSpaces.DataCase
      import AshAuthentication.AgentSpaces.Test

      alias AshAuthentication.AgentSpaces.{
        ApprovedUser,
        Identity,
        LooseUser,
        TeamUser,
        OpenUser,
        TestRepo,
        TestUser,
        UnreachableUser
      }
    end
  end

  setup tags do
    pid =
      Ecto.Adapters.SQL.Sandbox.start_owner!(AshAuthentication.AgentSpaces.TestRepo,
        shared: not tags[:async]
      )

    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  @doc "Counts the writes (INSERT and UPDATE statements) this process makes while `fun` runs."
  def count_writes(fun) do
    ref = make_ref()
    parent = self()
    id = "count-writes-#{inspect(ref)}"

    :telemetry.attach(
      id,
      [:ash_authentication, :agent_spaces, :test_repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if self() == parent and query =~ ~r/^\s*(INSERT|UPDATE)/i, do: send(parent, {ref, :write})
      end,
      nil
    )

    try do
      result = fun.()
      {result, drain(ref, 0)}
    after
      :telemetry.detach(id)
    end
  end

  defp drain(ref, n) do
    receive do
      {^ref, :write} -> drain(ref, n + 1)
    after
      0 -> n
    end
  end
end
