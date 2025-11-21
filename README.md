# QueueOfMatchmaking

A real-time matchmaking queue system built with Elixir, Phoenix, and GraphQL. Users are matched based on rank proximity with gradual expansion over time.


## Prerequisites

- **Elixir** 1.18+ ([Installation guide](https://elixir-lang.org/install.html))
- **Erlang/OTP** 25+ (usually installed with Elixir)

### Installing Elixir

**macOS:**
```bash
brew install elixir
```

## Setup

1. **Install dependencies:**
   ```bash
   mix deps.get
   ```

2. **Compile the project:**
   ```bash
   mix compile
   ```

## Running Tests

**Run all tests:**
```bash
mix test
```

## Running the Server

**Start the Phoenix server:**
```bash
mix phx.server
```

Server will start on `http://localhost:4001` with:
- **GraphQL endpoint:** `http://localhost:4001/graphql`
- **GraphiQL interface:** `http://localhost:4001/graphiql`
- **WebSocket endpoint:** `ws://localhost:4001/socket`

## Usage

### 1. Open GraphiQL

Navigate to `http://localhost:4001/graphiql` in your browser.

### 2. Subscribe to Match Notifications

In **Tab 1**, subscribe to matches for a user:
```graphql
subscription {
  matchFound(userId: "player1") {
    users {
      userId
      userRank
    }
  }
}
```

### 3. Add Users to Queue

In **Tab 2**, add users with ranks:
```graphql
mutation {
  addRequest(userId: "player1", rank: 1500) {
    ok
    error
  }
}
```

```graphql
mutation {
  addRequest(userId: "player2", rank: 1510) {
    ok
    error
  }
}
```

When two compatible users are in the queue, they'll be matched automatically and the subscription will receive:
```json
{
  "data": {
    "matchFound": {
      "users": [
        { "userId": "player1", "userRank": 1500 },
        { "userId": "player2", "userRank": 1510 }
      ]
    }
  }
}
```

## Matching Algorithm

### Gradual Rank Expansion

Users are matched by closest rank difference. The acceptable range expands the longer users wait:

| Wait Time | Acceptable Range |
|-----------|------------------|
| 0-5 seconds | ±20 |
| 5-10 seconds | ±50 |
| 10-20 seconds | ±100 |
| 20+ seconds | Unlimited |

**Example:**
- Player A (rank 1500) and Player B (rank 1510) → Difference: 10 → Match immediately (within ±20)
- Player A (rank 1500) and Player C (rank 1560) → Difference: 60 → Match after 5 seconds (within ±50)
- Player A (rank 1500) and Player D (rank 2000) → Difference: 500 → Match after 20 seconds (unlimited)

### Periodic Matching

A background process checks for matches every 5 seconds (1 second in tests) to ensure users who narrowly missed immediate matching get paired as the acceptable range expands.

## Configuration

Edit `config/config.exs` to customize:

```elixir
config :queue_of_matchmaking,
  match_check_interval_ms: 5_000,      # How often to check for matches
  max_matched_history: 100,            # Max matches to keep in history
  genserver_timeout: 10_000,           # GenServer call timeout
  expansion_tiers: [                    # Rank expansion tiers
    {5, 20},   # After 5s wait, accept ±20 rank difference
    {10, 50},  # After 10s wait, accept ±50
    {20, 100}  # After 20s wait, accept ±100
  ]
```

**Test configuration** (`config/test.exs`):
```elixir
config :queue_of_matchmaking,
  match_check_interval_ms: 1_000  # Faster matching for tests
```

## Architecture

```
GraphQL Request
     ↓
QueueManager (GenServer)
     ↓
In-memory Queue + ETS
     ↓
Periodic Matching (every 5s)
     ↓
Absinthe Subscriptions (WebSocket)
     ↓
Client Notifications
```