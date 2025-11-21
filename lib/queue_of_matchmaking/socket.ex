defmodule QueueOfMatchmaking.Socket do
  use Phoenix.Socket
  use Absinthe.Phoenix.Socket, schema: QueueOfMatchmaking.Schema

  channel "__absinthe__:*", Absinthe.Phoenix.Channel

  def connect(_params, socket, _connect_info) do
    {:ok, socket}
  end

  def id(_socket), do: nil
end
