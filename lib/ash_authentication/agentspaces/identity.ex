defmodule AshAuthentication.AgentSpaces.Identity do
  @moduledoc """
  The identity a web portal's edge passes on in the `x-agentspaces-identity` header.

  The header is a JSON object, base64url-encoded without padding. It carries no signature:
  the edge is the only way into the machine, and it removes every `x-agentspaces-*` header
  a client sends before it adds its own. See
  [the identity header](https://docs.agent-spaces.eu/building-blocks/web-portals/service/#the-identity-header).

  Only version 1 is understood: a header with another `v` is refused, as is one whose
  `kind` is not one of version 1's.

  The fields:

    * `:portal` - the portal's id.
    * `:sub` - the user: stable for as long as they have an account in this portal.
    * `:kind` - `:session` (a browser, or a bearer token of a signed-in user), `:oauth`
      (an OAuth access token: MCP and API clients), `:service` (the auth service itself, at
      the sign-up approval call) or `:developer` (one of the space's developers, at the
      developer MCP path).
    * `:sid` - the sign-in session, when there is one.
    * `:scope` - the granted scopes, split on spaces (`[]` when there are none).
    * `:email`, `:name`, `:locale` - when known.
    * `:client_id` - the OAuth client, for `:oauth`.
    * `:exp` - when the token behind the request expires (Unix seconds).
  """

  @header "x-agentspaces-identity"
  @kinds %{
    "session" => :session,
    "oauth" => :oauth,
    "service" => :service,
    "developer" => :developer
  }

  @enforce_keys [:sub, :kind]
  defstruct v: 1,
            portal: nil,
            sub: nil,
            kind: nil,
            sid: nil,
            scope: [],
            email: nil,
            name: nil,
            locale: nil,
            client_id: nil,
            exp: nil

  @type kind :: :session | :oauth | :service | :developer

  @type t :: %__MODULE__{
          v: 1,
          portal: String.t() | nil,
          sub: String.t(),
          kind: kind(),
          sid: String.t() | nil,
          scope: [String.t()],
          email: String.t() | nil,
          name: String.t() | nil,
          locale: String.t() | nil,
          client_id: String.t() | nil,
          exp: integer | nil
        }

  @typedoc "Why a header was not accepted."
  @type error :: :missing | :malformed | {:unknown_version, term} | {:unknown_kind, term}

  @doc "The header's name, `#{@header}`."
  @spec header() :: String.t()
  def header, do: @header

  @doc "The kinds version 1 knows."
  @spec kinds() :: [kind()]
  def kinds, do: Map.values(@kinds)

  @doc """
  Reads the identity from a request's headers: a `Plug.Conn`, or a list or map of headers
  (a LiveView's `x_headers` connect info).
  """
  @spec from_headers(Plug.Conn.t() | [{String.t(), String.t()}] | map) ::
          {:ok, t} | {:error, error}
  def from_headers(%Plug.Conn{} = conn) do
    conn |> Plug.Conn.get_req_header(@header) |> from_values()
  end

  def from_headers(headers) when is_map(headers) do
    headers |> Map.to_list() |> from_headers()
  end

  def from_headers(headers) when is_list(headers) do
    headers
    |> Enum.filter(fn {key, _value} -> String.downcase(key) == @header end)
    |> Enum.map(&elem(&1, 1))
    |> from_values()
  end

  # The edge sends exactly one; more than one did not come from the edge alone.
  defp from_values([value]), do: decode(value)
  defp from_values([]), do: {:error, :missing}
  defp from_values([_ | _]), do: {:error, :malformed}

  @doc """
  Decodes a header value.

      iex> header = AshAuthentication.AgentSpaces.Identity.encode(%{sub: "u1", kind: :session})
      iex> {:ok, identity} = AshAuthentication.AgentSpaces.Identity.decode(header)
      iex> {identity.sub, identity.kind}
      {"u1", :session}
  """
  @spec decode(String.t() | nil) :: {:ok, t} | {:error, error}
  def decode(nil), do: {:error, :missing}
  def decode(""), do: {:error, :missing}

  def decode(value) when is_binary(value) do
    with {:ok, json} <- Base.url_decode64(String.trim_trailing(value, "="), padding: false),
         {:ok, %{} = fields} <- Jason.decode(json) do
      from_map(fields)
    else
      _ -> {:error, :malformed}
    end
  end

  defp from_map(%{"v" => 1} = fields) do
    with {:ok, sub} <- required_string(fields, "sub"),
         {:ok, kind} <- kind(fields["kind"]),
         {:ok, scope} <- scope(fields["scope"]),
         {:ok, exp} <- optional_integer(fields["exp"]),
         {:ok, strings} <- optional_strings(fields, ~w(portal sid email name locale client_id)) do
      {:ok,
       struct!(
         __MODULE__,
         [sub: sub, kind: kind, scope: scope, exp: exp] ++ strings
       )}
    end
  end

  defp from_map(%{"v" => v}), do: {:error, {:unknown_version, v}}
  defp from_map(_fields), do: {:error, :malformed}

  defp required_string(fields, key) do
    case fields[key] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, :malformed}
    end
  end

  defp kind(kind) do
    case Map.fetch(@kinds, kind) do
      {:ok, kind} -> {:ok, kind}
      :error -> {:error, {:unknown_kind, kind}}
    end
  end

  defp scope(nil), do: {:ok, []}
  defp scope(scope) when is_binary(scope), do: {:ok, String.split(scope, " ", trim: true)}
  defp scope(_scope), do: {:error, :malformed}

  defp optional_integer(nil), do: {:ok, nil}
  defp optional_integer(value) when is_integer(value), do: {:ok, value}
  defp optional_integer(_value), do: {:error, :malformed}

  defp optional_strings(fields, keys) do
    Enum.reduce_while(keys, {:ok, []}, fn key, {:ok, acc} ->
      case fields[key] do
        nil ->
          {:cont, {:ok, acc}}

        "" ->
          {:cont, {:ok, acc}}

        value when is_binary(value) ->
          {:cont, {:ok, [{String.to_existing_atom(key), value} | acc]}}

        _ ->
          {:halt, {:error, :malformed}}
      end
    end)
  end

  @doc """
  Encodes an identity as the edge does: a struct, or a map or keyword list of its fields
  (`:sub` and `:kind` at least; `:v` defaults to 1). For tests and the dev stand-in for the
  edge; an app behind a portal never needs it.
  """
  @spec encode(t | map | keyword) :: String.t()
  def encode(%__MODULE__{} = identity), do: identity |> Map.from_struct() |> encode()
  def encode(fields) when is_list(fields), do: fields |> Map.new() |> encode()

  def encode(fields) when is_map(fields) do
    fields
    |> Map.new(fn {key, value} -> {to_string(key), json_value(to_string(key), value)} end)
    |> Map.put_new("v", 1)
    |> Map.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  defp json_value("kind", kind) when is_atom(kind) and not is_nil(kind), do: Atom.to_string(kind)
  defp json_value("scope", scope) when is_list(scope), do: Enum.join(scope, " ")
  defp json_value(_key, value), do: value
end
