defmodule QueueOfMatchmaking.Router do
  use Plug.Router

  plug(:match)
  plug(:dispatch)

  forward("/graphql",
    to: Absinthe.Plug,
    init_opts: [schema: QueueOfMatchmaking.Schema]
  )

  forward("/graphiql",
    to: Absinthe.Plug.GraphiQL,
    init_opts: [
      schema: QueueOfMatchmaking.Schema,
      interface: :playground,
      socket: QueueOfMatchmaking.Socket
    ]
  )

  match _ do
    send_resp(conn, 404, "Not found")
  end
end
