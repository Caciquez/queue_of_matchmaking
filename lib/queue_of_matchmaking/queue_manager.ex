defmodule QueueOfMatchmaking.QueueManager do
  @moduledoc """
  Router for the matchmaking queue system.

  Routes requests to rank-based partitions for distributed processing.
  Each partition handles ~1000 ranks (configurable) with its own ETS table.

  This provides:
  - O(1) partition lookup
  - Distributed load across multiple GenServers
  - Reduced contention compared to single-process queue
  """
  use GenServer
  require Logger

  alias QueueOfMatchmaking.{PartitionSupervisor, Partition}

  @genserver_timeout Application.compile_env(:queue_of_matchmaking, :genserver_timeout, 10_000)

  # Client API

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, Keyword.put_new(opts, :name, __MODULE__))
  end

  @doc """
  Adds a user to the matchmaking queue.
  Routes to the appropriate partition based on rank.
  """
  @spec add_request(String.t(), non_neg_integer()) :: {:ok, :added} | {:error, String.t()}
  def add_request(user_id, rank) do
    GenServer.call(__MODULE__, {:add_request, user_id, rank}, @genserver_timeout)
  end

  if Mix.env() == :test do
    @doc """
    Gets the current queue state across all partitions (for testing purposes only).
    """
    @spec get_queue() :: map()
    def get_queue do
      GenServer.call(__MODULE__, :get_queue, @genserver_timeout)
    end

    @doc """
    Clears the queue across all partitions (for testing purposes only).
    """
    @spec clear_queue() :: :ok
    def clear_queue do
      GenServer.call(__MODULE__, :clear_queue, @genserver_timeout)
    end
  end

  # Server Callbacks

  @impl true
  def init(:ok) do
    {:ok, %{}}
  end

  @impl true
  def handle_call({:add_request, user_id, rank}, _from, state) do
    with :ok <- validate_user_id(user_id),
         :ok <- validate_rank(rank),
         {:ok, partition_pid} <- PartitionSupervisor.get_partition(rank) do
      case Partition.add_request(partition_pid, user_id, rank) do
        {:ok, :added} ->
          {:reply, {:ok, :added}, state}

        {:error, reason} ->
          {:reply, {:error, reason}, state}
      end
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call(:get_queue, _from, state) do
    ## NOTE: Aggregate queue and matched_pairs from all active partitions
    all_partitions = Registry.select(QueueOfMatchmaking.PartitionRegistry, [{{:_, :"$1", :_}, [], [:"$1"]}])

    queue =
      all_partitions
      |> Enum.flat_map(fn partition_pid ->
        Partition.get_users(partition_pid)
      end)

    matched_pairs =
      all_partitions
      |> Enum.flat_map(fn partition_pid ->
        Partition.get_matched_pairs(partition_pid)
      end)

    {:reply, %{queue: queue, matched_pairs: matched_pairs}, state}
  end

  @impl true
  def handle_call(:clear_queue, _from, state) do
    ## NOTE: Clear all active partitions
    all_partitions = Registry.select(QueueOfMatchmaking.PartitionRegistry, [{{:_, :"$1", :_}, [], [:"$1"]}])

    Enum.each(all_partitions, fn partition_pid ->
      Partition.clear(partition_pid)
    end)

    {:reply, :ok, state}
  end

  # Private Functions

  defp validate_user_id(user_id) when is_binary(user_id) and byte_size(user_id) > 0, do: :ok
  defp validate_user_id(_), do: {:error, "User ID must be a non-empty string"}

  defp validate_rank(rank) when is_integer(rank) and rank >= 0, do: :ok
  defp validate_rank(_), do: {:error, "Rank must be a non-negative integer"}
end
