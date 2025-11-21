import Config

config :queue_of_matchmaking, QueueOfMatchmaking.Endpoint,
  pubsub_server: QueueOfMatchmaking.PubSub,
  http: [port: 4001],
  server: true,
  secret_key_base: "RjF8aBxLqJmGvQMvY8Jx8Bn4fN5bXQC8h3XxN8fQlP9KbL2Km3Zr1Vq5Wx7Yp4Tc"

config :queue_of_matchmaking,
  match_check_interval_ms: 5_000,
  cross_partition_check_interval_ms: 10_000,
  max_matched_history: 100,
  genserver_timeout: 10_000,
  partition_size: 1000,
  expansion_tiers: [
    {5, 20},
    {10, 50},
    {20, 100}
  ]

import_config "#{config_env()}.exs"
