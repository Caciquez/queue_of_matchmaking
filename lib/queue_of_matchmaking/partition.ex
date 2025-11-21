defmodule QueueOfMatchmaking.Partition do
  @moduledoc """
  Manages a partition of the matchmaking queue.

  Each partition handles a specific rank range (e.g., 0-999, 1000-1999).
  Uses ETS for fast O(log n) operations within the partition.
  """
  use GenServer
  require Logger

  alias QueueOfMatchmaking.Types.{QueueRequest, MatchedPair, MatchedUser}

  @match_check_interval_ms Application.compile_env(:queue_of_matchmaking, :match_check_interval_ms, 5_000)
  @max_matched_history Application.compile_env(:queue_of_matchmaking, :max_matched_history, 100)
  @expansion_tiers Application.compile_env(:queue_of_matchmaking, :expansion_tiers, [{5, 20}, {10, 50}, {20, 100}])

  # Client API

  @spec start_link(non_neg_integer()) :: GenServer.on_start()
  def start_link(partition_id) do
    GenServer.start_link(__MODULE__, partition_id, name: via_tuple(partition_id))
  end

  @doc """
  Adds a user to this partition.
  """
  @spec add_request(pid(), String.t(), non_neg_integer()) :: {:ok, :added} | {:error, String.t()}
  def add_request(partition_pid, user_id, rank) do
    GenServer.call(partition_pid, {:add_request, user_id, rank})
  end

  @doc """
  Gets all users in this partition (for testing/debugging).
  """
  @spec get_users(pid()) :: [QueueRequest.t()]
  def get_users(partition_pid) do
    GenServer.call(partition_pid, :get_users)
  end

  @doc """
  Gets matched pairs from this partition (for testing).
  """
  @spec get_matched_pairs(pid()) :: [MatchedPair.t()]
  def get_matched_pairs(partition_pid) do
    GenServer.call(partition_pid, :get_matched_pairs)
  end

  @doc """
  Gets the user with the highest rank in this partition (for cross-partition matching).
  Returns {user_id, rank, inserted_at} or nil.
  """
  @spec get_highest_rank_user(pid()) :: {String.t(), non_neg_integer(), DateTime.t()} | nil
  def get_highest_rank_user(partition_pid) do
    GenServer.call(partition_pid, :get_highest_rank_user)
  end

  @doc """
  Gets the user with the lowest rank in this partition (for cross-partition matching).
  Returns {user_id, rank, inserted_at} or nil.
  """
  @spec get_lowest_rank_user(pid()) :: {String.t(), non_neg_integer(), DateTime.t()} | nil
  def get_lowest_rank_user(partition_pid) do
    GenServer.call(partition_pid, :get_lowest_rank_user)
  end

  @doc """
  Removes a specific user from this partition.
  """
  @spec remove_user(pid(), String.t()) :: :ok | {:error, :not_found}
  def remove_user(partition_pid, user_id) do
    GenServer.call(partition_pid, {:remove_user, user_id})
  end

  @doc """
  Records a match in this partition's history (for cross-partition matches).
  """
  @spec record_match(pid(), MatchedPair.t()) :: :ok
  def record_match(partition_pid, matched_pair) do
    GenServer.cast(partition_pid, {:record_match, matched_pair})
  end

  @doc """
  Clears all users from this partition (for testing).
  """
  @spec clear(pid()) :: :ok
  def clear(partition_pid) do
    GenServer.call(partition_pid, :clear)
  end

  # Server Callbacks

  @impl true
  def init(partition_id) do
    partition_size = QueueOfMatchmaking.PartitionSupervisor.partition_size()
    min_rank = partition_id * partition_size
    max_rank = (partition_id + 1) * partition_size - 1

    ## NOTE: Each partition has its own ETS table
    ## This distributes load and reduces contention
    table = :ets.new(:"partition_#{partition_id}", [
      :set,
      :public,
      read_concurrency: true
    ])

    ## NOTE: Periodic matching within partition
    {:ok, timer_ref} = :timer.send_interval(@match_check_interval_ms, self(), :check_matches)

    Logger.debug("Started partition #{partition_id} (ranks #{min_rank}-#{max_rank})")

    {:ok,
     %{
       partition_id: partition_id,
       table: table,
       min_rank: min_rank,
       max_rank: max_rank,
       timer_ref: timer_ref,
       matched_pairs: []
     }}
  end

  @impl true
  def terminate(_reason, state) do
    if state.timer_ref, do: :timer.cancel(state.timer_ref)
    if state.table, do: :ets.delete(state.table)
    :ok
  end

  @impl true
  def handle_call({:add_request, user_id, rank}, _from, state) do
    ## NOTE: Validate rank is within partition bounds
    if rank < state.min_rank or rank > state.max_rank do
      {:reply, {:error, "Rank #{rank} not in partition range"}, state}
    else
      case :ets.lookup(state.table, user_id) do
        [] ->
          inserted_at = DateTime.utc_now()
          :ets.insert(state.table, {user_id, rank, inserted_at})

          ## NOTE: Try to find match immediately
          case find_best_match(state.table) do
            {:ok, matched_pair} ->
              publish_match(matched_pair)
              Logger.info("Match found in partition #{state.partition_id}: #{inspect(matched_pair)}")

              new_matched_pairs =
                [matched_pair | state.matched_pairs]
                |> Enum.take(@max_matched_history)

              {:reply, {:ok, :added}, %{state | matched_pairs: new_matched_pairs}}

            :no_match ->
              {:reply, {:ok, :added}, state}
          end

        _ ->
          {:reply, {:error, "User is already in the queue"}, state}
      end
    end
  end

  @impl true
  def handle_call(:get_users, _from, state) do
    users =
      :ets.tab2list(state.table)
      |> Enum.map(fn {user_id, rank, inserted_at} ->
        %QueueRequest{user_id: user_id, rank: rank, inserted_at: inserted_at}
      end)

    {:reply, users, state}
  end

  @impl true
  def handle_call(:get_matched_pairs, _from, state) do
    {:reply, state.matched_pairs, state}
  end

  @impl true
  def handle_call(:get_highest_rank_user, _from, state) do
    result =
      :ets.tab2list(state.table)
      |> Enum.max_by(fn {_user_id, rank, _inserted_at} -> rank end, fn -> nil end)

    {:reply, result, state}
  end

  @impl true
  def handle_call(:get_lowest_rank_user, _from, state) do
    result =
      :ets.tab2list(state.table)
      |> Enum.min_by(fn {_user_id, rank, _inserted_at} -> rank end, fn -> nil end)

    {:reply, result, state}
  end

  @impl true
  def handle_call({:remove_user, user_id}, _from, state) do
    case :ets.lookup(state.table, user_id) do
      [] ->
        {:reply, {:error, :not_found}, state}

      _ ->
        :ets.delete(state.table, user_id)
        {:reply, :ok, state}
    end
  end

  @impl true
  def handle_call(:clear, _from, state) do
    :ets.delete_all_objects(state.table)
    {:reply, :ok, %{state | matched_pairs: []}}
  end

  @impl true
  def handle_cast({:record_match, matched_pair}, state) do
    new_matched_pairs =
      [matched_pair | state.matched_pairs]
      |> Enum.take(@max_matched_history)

    {:noreply, %{state | matched_pairs: new_matched_pairs}}
  end

  @impl true
  def handle_info(:check_matches, state) do
    case find_best_match(state.table) do
      {:ok, matched_pair} ->
        publish_match(matched_pair)
        Logger.info("Periodic match in partition #{state.partition_id}: #{inspect(matched_pair)}")

        new_matched_pairs =
          [matched_pair | state.matched_pairs]
          |> Enum.take(@max_matched_history)

        {:noreply, %{state | matched_pairs: new_matched_pairs}}

      :no_match ->
        {:noreply, state}
    end
  end

  # Private Functions

  defp via_tuple(partition_id) do
    {:via, Registry, {QueueOfMatchmaking.PartitionRegistry, partition_id}}
  end

  defp find_best_match(table) do
    case :ets.info(table, :size) do
      size when size < 2 -> :no_match
      _ -> scan_for_best_match(table)
    end
  end

  defp scan_for_best_match(table) do
    now = DateTime.utc_now()
    all_entries = :ets.tab2list(table)

    candidates =
      for {user_id1, rank1, inserted_at1} <- all_entries,
          {user_id2, rank2, inserted_at2} <- all_entries,
          user_id1 < user_id2 do
        rank_diff = abs(rank1 - rank2)
        wait_time1 = DateTime.diff(now, inserted_at1)
        wait_time2 = DateTime.diff(now, inserted_at2)
        max_wait = max(wait_time1, wait_time2)
        acceptable_range = calculate_acceptable_range(max_wait)

        {user_id1, rank1, user_id2, rank2, rank_diff, acceptable_range, max_wait}
      end

    case candidates
         |> Enum.filter(fn {_u1, _r1, _u2, _r2, diff, range, _wait} ->
           range == :infinity or diff <= range
         end)
         |> Enum.sort_by(fn {_u1, _r1, _u2, _r2, diff, _range, wait} -> {diff, -wait} end)
         |> List.first() do
      nil ->
        :no_match

      {user_id1, rank1, user_id2, rank2, _diff, _range, _wait} ->
        :ets.delete(table, user_id1)
        :ets.delete(table, user_id2)

        matched_pair = %MatchedPair{
          users: [
            %MatchedUser{user_id: user_id1, user_rank: rank1},
            %MatchedUser{user_id: user_id2, user_rank: rank2}
          ]
        }

        {:ok, matched_pair}
    end
  end

  defp calculate_acceptable_range(wait_seconds) do
    Enum.find_value(@expansion_tiers, :infinity, fn {threshold, range} ->
      if wait_seconds < threshold, do: range
    end)
  end

  defp publish_match(matched_pair) do
    Enum.each(matched_pair.users, fn user ->
      Absinthe.Subscription.publish(
        QueueOfMatchmaking.Endpoint,
        matched_pair,
        match_found: user.user_id
      )
    end)
  end
end
