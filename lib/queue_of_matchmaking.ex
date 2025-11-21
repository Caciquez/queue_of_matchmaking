defmodule QueueOfMatchmaking do
  @moduledoc """
  QueueOfMatchmaking is a matchmaking queue application that uses GraphQL.

  ## Features

  - In-memory queue for storing matchmaking requests
  - GraphQL mutation for adding users to the queue
  - GraphQL subscription for receiving match notifications
  - Automatic matching based on closest rank difference

  ## API Usage

  ### Mutation: addRequest

  Add a user to the matchmaking queue:

  ```graphql
  mutation {
    addRequest(userId: "Player123", rank: 1500) {
      ok
      error
    }
  }
  ```

  ### Subscription: matchFound

  Subscribe to match notifications:

  ```graphql
  subscription {
    matchFound(userId: "Player123") {
      users {
        userId
        userRank
      }
    }
  }
  ```

  ## Starting the Application

  The application starts automatically when you run:

  ```bash
  mix run --no-halt
  ```

  Or in interactive mode:

  ```bash
  iex -S mix
  ```

  The GraphQL endpoint will be available at http://localhost:4000/graphql
  """
end
