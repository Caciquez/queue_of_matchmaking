import Config

# Test environment configuration
config :queue_of_matchmaking,
  match_check_interval_ms: 1_000,
  cross_partition_check_interval_ms: 2_000

# Disable logs during tests for cleaner output
config :logger, level: :warning
