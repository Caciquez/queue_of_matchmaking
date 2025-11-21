defmodule QueueOfMatchmaking.PartitionSupervisor do
  @moduledoc """
  DynamicSupervisor that manages rank-based partitions.

  Each partition handles a range of 1000 ranks (configurable).
  Partitions are created on-demand when users join the queue.
  """
  use DynamicSupervisor

  @partition_size Application.compile_env(:queue_of_matchmaking, :partition_size, 1000)

  def start_link(init_arg) do
    DynamicSupervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @impl true
  def init(_init_arg) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  @doc """
  Gets or creates a partition for the given rank.
  Returns the partition PID.
  """
  @spec get_partition(non_neg_integer()) :: {:ok, pid()} | {:error, term()}
  def get_partition(rank) do
    partition_id = div(rank, @partition_size)

    case Registry.lookup(QueueOfMatchmaking.PartitionRegistry, partition_id) do
      [{pid, _}] ->
        {:ok, pid}

      [] ->
        start_partition(partition_id)
    end
  end

  @doc """
  Gets the partition size configuration.
  """
  @spec partition_size() :: non_neg_integer()
  def partition_size, do: @partition_size

  # Private Functions

  defp start_partition(partition_id) do
    child_spec = %{
      id: {:partition, partition_id},
      start: {QueueOfMatchmaking.Partition, :start_link, [partition_id]},
      restart: :transient
    }

    case DynamicSupervisor.start_child(__MODULE__, child_spec) do
      {:ok, pid} ->
        {:ok, pid}

      {:error, {:already_started, pid}} ->
        {:ok, pid}

      error ->
        error
    end
  end
end
