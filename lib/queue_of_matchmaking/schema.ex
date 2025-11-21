defmodule QueueOfMatchmaking.Schema do
  @moduledoc """
  GraphQL schema for the matchmaking queue.
  Defines mutations, subscriptions, and types.
  """
  use Absinthe.Schema

  def context(ctx) do
    Map.put(ctx, :pubsub, QueueOfMatchmaking.Endpoint)
  end

  def plugins do
    [Absinthe.Middleware.Batch] ++ Absinthe.Plugin.defaults()
  end

  # Types

  object :user do
    field :user_id, non_null(:string)
    field :user_rank, non_null(:integer)
  end

  object :match_payload do
    field :users, non_null(list_of(non_null(:user)))
  end

  object :request_response do
    field :ok, non_null(:boolean)
    field :error, :string
  end

  # Query (required by Absinthe even if empty)
  query do
    field :health, :string do
      resolve fn _, _ -> {:ok, "ok"} end
    end
  end

  # Mutations

  mutation do
    @desc "Add a user to the matchmaking queue"
    field :add_request, non_null(:request_response) do
      arg(:user_id, non_null(:string))
      arg(:rank, non_null(:integer))

      resolve(&resolve_add_request/3)
    end
  end

  # Subscriptions

  subscription do
    @desc "Subscribe to match notifications for a specific user"
    field :match_found, non_null(:match_payload) do
      arg(:user_id, non_null(:string))

      config(fn args, _context ->
        {:ok, topic: args.user_id}
      end)

      trigger(:match_found, topic: fn matched_pair ->
        # Return a list of topics (user IDs) that should receive this notification
        Enum.map(matched_pair.users, & &1.user_id)
      end)
    end
  end

  # Resolvers

  defp resolve_add_request(_parent, %{user_id: user_id, rank: rank}, _resolution) do
    case QueueOfMatchmaking.QueueManager.add_request(user_id, rank) do
      {:ok, :added} ->
        {:ok, %{ok: true, error: nil}}

      {:error, reason} ->
        {:ok, %{ok: false, error: reason}}
    end
  end
end
