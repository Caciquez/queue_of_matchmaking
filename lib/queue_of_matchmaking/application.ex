defmodule QueueOfMatchmaking.Application do
  @moduledoc """
  Application module for QueueOfMatchmaking.
  Starts the supervision tree including QueueManager, PubSub, and HTTP server.
  """
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    children = [
      # Start PubSub for Absinthe subscriptions
      {Phoenix.PubSub, name: QueueOfMatchmaking.PubSub},
      # Start Registry for partition tracking
      {Registry, keys: :unique, name: QueueOfMatchmaking.PartitionRegistry},
      # Start the Phoenix endpoint (includes HTTP server and WebSocket)
      QueueOfMatchmaking.Endpoint,
      # Start the Partition Supervisor (manages rank-based partitions)
      QueueOfMatchmaking.PartitionSupervisor,
      # Start the Queue Manager (routes requests to partitions)
      QueueOfMatchmaking.QueueManager,
      # Start the Cross-Partition Coordinator (handles boundary matches)
      QueueOfMatchmaking.CrossPartitionCoordinator,
      # Start Absinthe subscription supervisor
      {Absinthe.Subscription, QueueOfMatchmaking.Endpoint}
    ]

    opts = [strategy: :one_for_one, name: QueueOfMatchmaking.Supervisor]

    Logger.info("Starting QueueOfMatchmaking application on port 4001")
    Logger.info("GraphQL endpoint: http://localhost:4001/graphql")
    Logger.info("GraphiQL interface: http://localhost:4001/graphiql")
    Logger.info("WebSocket endpoint: ws://localhost:4001/socket")

    Supervisor.start_link(children, opts)
  end
end
