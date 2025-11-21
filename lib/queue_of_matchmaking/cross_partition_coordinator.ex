defmodule QueueOfMatchmaking.CrossPartitionCoordinator do
  @moduledoc """
  Coordinates matching across partition boundaries.

  Handles edge cases where best match spans partitions:
  - Partition 0: User A at rank 990
  - Partition 1: User B at rank 1010
  - Difference: 20 → Should match!

  Runs periodic checks (every 10s) to find boundary matches.
  """
  use GenServer
  require Logger

  alias QueueOfMatchmaking.Partition
  alias QueueOfMatchmaking.Types.{MatchedPair, MatchedUser}

  @check_interval_ms Application.compile_env(:queue_of_matchmaking, :cross_partition_check_interval_ms, 10_000)
  @expansion_tiers Application.compile_env(:queue_of_matchmaking, :expansion_tiers, [{5, 20}, {10, 50}, {20, 100}])

  # Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, Keyword.put_new(opts, :name, __MODULE__))
  end

  # Server Callbacks

  @impl true
  def init(:ok) do
    {:ok, timer_ref} = :timer.send_interval(@check_interval_ms, self(), :check_boundaries)
    Logger.info("Started CrossPartitionCoordinator (checking every #{@check_interval_ms}ms)")
    {:ok, %{timer_ref: timer_ref}}
  end

  @impl true
  def terminate(_reason, state) do
    if state.timer_ref, do: :timer.cancel(state.timer_ref)
    :ok
  end

  @impl true
  def handle_info(:check_boundaries, state) do
    ## NOTE: Get all active partition IDs sorted
    partition_ids =
      Registry.select(QueueOfMatchmaking.PartitionRegistry, [{{:"$1", :_, :_}, [], [:"$1"]}])
      |> Enum.sort()

    ## NOTE: Check each pair of adjacent partitions
    partition_ids
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.each(fn [partition_id1, partition_id2] ->
      check_boundary_match(partition_id1, partition_id2)
    end)

    {:noreply, state}
  end

  # Private Functions

  defp check_boundary_match(partition_id1, partition_id2) do
    ## NOTE: Only check adjacent partitions
    if partition_id2 != partition_id1 + 1 do
      :ok
    else
      case {get_partition_pid(partition_id1), get_partition_pid(partition_id2)} do
        {{:ok, pid1}, {:ok, pid2}} ->
          check_edge_users(pid1, pid2, partition_id1, partition_id2)

        _ ->
          :ok
      end
    end
  end

  defp get_partition_pid(partition_id) do
    case Registry.lookup(QueueOfMatchmaking.PartitionRegistry, partition_id) do
      [{pid, _}] -> {:ok, pid}
      [] -> :error
    end
  end

  defp check_edge_users(pid1, pid2, partition_id1, partition_id2) do
    highest_in_p1 = Partition.get_highest_rank_user(pid1)
    lowest_in_p2 = Partition.get_lowest_rank_user(pid2)

    case {highest_in_p1, lowest_in_p2} do
      {{user_id1, rank1, inserted_at1}, {user_id2, rank2, inserted_at2}} ->
        now = DateTime.utc_now()
        rank_diff = abs(rank1 - rank2)
        wait_time1 = DateTime.diff(now, inserted_at1)
        wait_time2 = DateTime.diff(now, inserted_at2)
        max_wait = max(wait_time1, wait_time2)

        if should_match?(rank_diff, max_wait) do
          create_cross_partition_match(
            pid1,
            pid2,
            user_id1,
            rank1,
            user_id2,
            rank2,
            partition_id1,
            partition_id2
          )
        end

      _ ->
        :ok
    end
  end

  defp should_match?(rank_diff, wait_seconds) do
    acceptable_range = calculate_acceptable_range(wait_seconds)
    acceptable_range == :infinity or rank_diff <= acceptable_range
  end

  defp calculate_acceptable_range(wait_seconds) do
    Enum.find_value(@expansion_tiers, :infinity, fn {threshold, range} ->
      if wait_seconds < threshold, do: range
    end)
  end

  defp create_cross_partition_match(
         pid1,
         pid2,
         user_id1,
         rank1,
         user_id2,
         rank2,
         partition_id1,
         partition_id2
       ) do
    ## NOTE: Remove users from both partitions atomically (as much as possible)
    case {Partition.remove_user(pid1, user_id1), Partition.remove_user(pid2, user_id2)} do
      {:ok, :ok} ->
        matched_pair = %MatchedPair{
          users: [
            %MatchedUser{user_id: user_id1, user_rank: rank1},
            %MatchedUser{user_id: user_id2, user_rank: rank2}
          ]
        }

        publish_match(matched_pair)

        Logger.info(
          "Cross-partition match: #{user_id1} (rank #{rank1}, partition #{partition_id1}) ↔ " <>
            "#{user_id2} (rank #{rank2}, partition #{partition_id2})"
        )

        # Record match in both partitions
        Partition.record_match(pid1, matched_pair)
        Partition.record_match(pid2, matched_pair)

      {result1, result2} ->
        Logger.warning(
          "Failed to create cross-partition match: #{inspect(result1)}, #{inspect(result2)}"
        )

        :ok
    end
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
