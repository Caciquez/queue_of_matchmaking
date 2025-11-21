defmodule QueueOfMatchmaking.Endpoint do
  @moduledoc """
  Phoenix endpoint for serving GraphQL API with Absinthe.
  Handles both HTTP requests and WebSocket connections for subscriptions.
  """
  use Phoenix.Endpoint, otp_app: :queue_of_matchmaking
  use Absinthe.Phoenix.Endpoint

  socket "/socket", QueueOfMatchmaking.Socket,
    websocket: true,
    longpoll: false

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json, Absinthe.Plug.Parser],
    pass: ["*/*"],
    json_decoder: Jason

  plug QueueOfMatchmaking.Router
end
