defmodule QueueOfMatchmaking.QueueManager do
  @moduledoc """
  Manages the matchmaking queue with gradual rank expansion.

  Users are matched by closest rank difference. The acceptable range
  expands over time: ±20 (0-5s), ±50 (5-10s), ±100 (10-20s), unlimited (20s+).

  Periodic matching runs every 5 seconds to pair waiting users.
  """
  use GenServer
  require Logger

  alias QueueOfMatchmaking.Types.{QueueRequest, MatchedPair, MatchedUser}

  @match_check_interval_ms Application.compile_env(:queue_of_matchmaking, :match_check_interval_ms, 5_000)
  @max_matched_history Application.compile_env(:queue_of_matchmaking, :max_matched_history, 100)
  @genserver_timeout Application.compile_env(:queue_of_matchmaking, :genserver_timeout, 10_000)
  @expansion_tiers Application.compile_env(:queue_of_matchmaking, :expansion_tiers, [{5, 20}, {10, 50}, {20, 100}])

  # Client API

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, Keyword.put_new(opts, :name, __MODULE__))
  end

  @doc """
  Adds a user to the matchmaking queue.
  Returns {:ok, :added} if successful, {:error, reason} otherwise.
  """
  @spec add_request(String.t(), non_neg_integer()) :: {:ok, :added} | {:error, String.t()}
  def add_request(user_id, rank) do
    GenServer.call(__MODULE__, {:add_request, user_id, rank}, @genserver_timeout)
  end

  if Mix.env() == :test do
    @doc """
    Gets the current queue state (for testing purposes only).
    """
    @spec get_queue() :: map()
    def get_queue do
      GenServer.call(__MODULE__, :get_queue, @genserver_timeout)
    end

    @doc """
    Clears the queue (for testing purposes only).
    """
    @spec clear_queue() :: :ok
    def clear_queue do
      GenServer.call(__MODULE__, :clear_queue, @genserver_timeout)
    end
  end

  # Server Callbacks

  @impl true
  def init(:ok) do
    ## NOTE: Timer enables gradual expansion as users wait longer
    {:ok, timer_ref} = :timer.send_interval(@match_check_interval_ms, self(), :check_matches)
    {:ok, %{queue: [], matched_pairs: [], timer_ref: timer_ref}}
  end

  @impl true
  def terminate(_reason, state) do
    if state.timer_ref, do: :timer.cancel(state.timer_ref)
    :ok
  end

  @impl true
  def handle_call({:add_request, user_id, rank}, _from, state) do
    with :ok <- validate_user_id(user_id),
         :ok <- validate_rank(rank),
         :ok <- check_not_in_queue(user_id, state.queue) do
      new_request = %QueueRequest{user_id: user_id, rank: rank, inserted_at: DateTime.utc_now()}
      new_queue = [new_request | state.queue]
      new_state = %{state | queue: new_queue}

      case find_best_match(new_request, new_queue) do
        {:ok, matched_pair, remaining_queue} ->
          Logger.info("Match found: #{inspect(matched_pair)}")
          publish_match(matched_pair)

          ## NOTE: Cap history to prevent memory leak in long-running processes
          new_matched_pairs =
            [matched_pair | state.matched_pairs]
            |> Enum.take(@max_matched_history)

          {:reply, {:ok, :added},
           %{new_state | queue: remaining_queue, matched_pairs: new_matched_pairs}}

        :no_match ->
          {:reply, {:ok, :added}, new_state}
      end
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call(:get_queue, _from, state) do
    {:reply, state, state}
  end

  @impl true
  def handle_call(:clear_queue, _from, _state) do
    {:reply, :ok, %{queue: [], matched_pairs: []}}
  end

  @impl true
  def handle_info(:check_matches, state) do
    ## NOTE: GenServer serializes messages, no race conditions possible
    case find_best_match(nil, state.queue) do
      {:ok, matched_pair, remaining_queue} ->
        Logger.info("Periodic match found: #{inspect(matched_pair)}")
        publish_match(matched_pair)

        new_matched_pairs =
          [matched_pair | state.matched_pairs]
          |> Enum.take(@max_matched_history)

        {:noreply,
         %{state | queue: remaining_queue, matched_pairs: new_matched_pairs}}

      :no_match ->
        {:noreply, state}
    end
  end

  # Private Functions

  defp validate_user_id(user_id) when is_binary(user_id) and byte_size(user_id) > 0, do: :ok
  defp validate_user_id(_), do: {:error, "User ID must be a non-empty string"}

  defp validate_rank(rank) when is_integer(rank) and rank >= 0, do: :ok
  defp validate_rank(_), do: {:error, "Rank must be a non-negative integer"}

  defp check_not_in_queue(user_id, queue) do
    if Enum.any?(queue, fn req -> req.user_id == user_id end) do
      {:error, "User is already in the queue"}
    else
      :ok
    end
  end

  defp find_best_match(_new_request, queue) when length(queue) < 2, do: :no_match

  defp find_best_match(_new_request, queue) do
    now = DateTime.utc_now()

    ## TODO: O(n²) - optimize with ETS ordered_set for production scale
    candidates =
      for req1 <- queue, req2 <- queue, req1.user_id < req2.user_id do
        rank_diff = abs(req1.rank - req2.rank)
        wait_time1 = DateTime.diff(now, req1.inserted_at)
        wait_time2 = DateTime.diff(now, req2.inserted_at)
        max_wait = max(wait_time1, wait_time2)
        acceptable_range = calculate_acceptable_range(max_wait)

        {req1, req2, rank_diff, acceptable_range, max_wait}
      end

    case candidates
         |> Enum.filter(fn {_r1, _r2, diff, range, _wait} ->
           range == :infinity or diff <= range
         end)
         |> Enum.sort_by(fn {_r1, _r2, diff, _range, wait} -> {diff, -wait} end)
         |> List.first() do
      nil ->
        :no_match

      {user1, user2, _diff, _range, _wait} ->
        matched_pair = %MatchedPair{
          users: [
            %MatchedUser{user_id: user1.user_id, user_rank: user1.rank},
            %MatchedUser{user_id: user2.user_id, user_rank: user2.rank}
          ]
        }

        remaining_queue =
          queue
          |> Enum.reject(fn req ->
            req.user_id == user1.user_id or req.user_id == user2.user_id
          end)

        {:ok, matched_pair, remaining_queue}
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
