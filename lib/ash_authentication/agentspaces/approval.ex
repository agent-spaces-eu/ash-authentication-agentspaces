defmodule AshAuthentication.AgentSpaces.Approval do
  @moduledoc """
  The answer to a web portal's sign-up approval call, as the `approve_signup` action
  returns it: approved, refused with a reason, or pending with a reason (the person is let
  in later, and opens their link again then). The `reason` is shown to the person signing
  up: write it for them.

  An app with its own rule defines the action on the user resource; the strategy then
  keeps it, and still records the approved user:

  ```elixir
  action :approve_signup, :struct do
    constraints instance_of: AshAuthentication.AgentSpaces.Approval
    argument :sub, :string, allow_nil?: false
    argument :email, :string
    argument :via, :string
    argument :locale, :string
    argument :data, :map
    argument :invite, :map
    argument :signup_link, :map

    run fn input, _context ->
      if String.ends_with?(input.arguments.email || "", "@example.com"),
        do: {:ok, AshAuthentication.AgentSpaces.Approval.approved()},
        else: {:ok, AshAuthentication.AgentSpaces.Approval.refused("Only example.com addresses may sign up.")}
    end
  end
  ```
  """

  defstruct status: :refused, reason: nil

  @type t :: %__MODULE__{status: :approved | :refused | :pending, reason: String.t() | nil}

  @doc "Approved: the account is made."
  @spec approved() :: t
  def approved, do: %__MODULE__{status: :approved}

  @doc "Refused: no account, and the sign-up page shows `reason` as an error."
  @spec refused(String.t()) :: t
  def refused(reason) when is_binary(reason), do: %__MODULE__{status: :refused, reason: reason}

  @doc "Pending: no account yet, the page shows `reason` as a notice and the link stays unspent."
  @spec pending(String.t()) :: t
  def pending(reason) when is_binary(reason), do: %__MODULE__{status: :pending, reason: reason}

  @doc "The JSON body the auth service expects."
  @spec to_json(t) :: map
  def to_json(%__MODULE__{status: :approved}), do: %{approved: true}

  def to_json(%__MODULE__{status: :pending, reason: reason}),
    do: %{approved: false, pending: true, reason: reason}

  def to_json(%__MODULE__{reason: reason}), do: %{approved: false, reason: reason}
end
