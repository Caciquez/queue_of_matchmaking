defmodule QueueOfMatchmakingTest do
  use ExUnit.Case
  alias QueueOfMatchmaking.QueueManager

  setup do
    # Clear the queue before each test
    QueueManager.clear_queue()
    :ok
  end

  describe "QueueManager" do
    test "adds a user to the queue successfully" do
      assert {:ok, :added} = QueueManager.add_request("player1", 1500)
      state = QueueManager.get_queue()
      assert length(state.queue) == 1
      assert hd(state.queue).user_id == "player1"
      assert hd(state.queue).rank == 1500
    end

    test "rejects adding the same user twice" do
      assert {:ok, :added} = QueueManager.add_request("player1", 1500)
      assert {:error, "User is already in the queue"} = QueueManager.add_request("player1", 1600)
    end

    test "rejects empty user ID" do
      assert {:error, "User ID must be a non-empty string"} = QueueManager.add_request("", 1500)
    end

    test "rejects negative rank" do
      assert {:error, "Rank must be a non-negative integer"} =
               QueueManager.add_request("player1", -10)
    end

    test "matches two users with close ranks" do
      assert {:ok, :added} = QueueManager.add_request("player1", 1500)
      assert {:ok, :added} = QueueManager.add_request("player2", 1480)

      # Both users should be matched and removed from queue
      state = QueueManager.get_queue()
      assert length(state.queue) == 0
      assert length(state.matched_pairs) == 1

      match = hd(state.matched_pairs)
      user_ids = Enum.map(match.users, & &1.user_id)
      assert "player1" in user_ids
      assert "player2" in user_ids
    end

    test "finds best match among multiple users" do
      assert {:ok, :added} = QueueManager.add_request("player1", 1500)
      assert {:ok, :added} = QueueManager.add_request("player2", 1200)
      assert {:ok, :added} = QueueManager.add_request("player3", 1490)

      # player1 and player3 should match (difference of 10)
      # player2 should remain in queue
      state = QueueManager.get_queue()
      assert length(state.queue) == 1
      assert hd(state.queue).user_id == "player2"

      match = hd(state.matched_pairs)
      user_ids = Enum.map(match.users, & &1.user_id)
      assert "player1" in user_ids
      assert "player3" in user_ids
    end

    test "handles concurrent requests" do
      # Simulate concurrent requests
      tasks =
        for i <- 1..10 do
          Task.async(fn ->
            QueueManager.add_request("player#{i}", 1000 + i * 10)
          end)
        end

      results = Enum.map(tasks, &Task.await/1)

      # All requests should succeed
      assert Enum.all?(results, fn result -> match?({:ok, :added}, result) end)

      # Should have 5 matched pairs
      state = QueueManager.get_queue()
      assert length(state.matched_pairs) == 5
      assert length(state.queue) == 0
    end

    test "accepts rank of zero" do
      assert {:ok, :added} = QueueManager.add_request("player1", 0)
      state = QueueManager.get_queue()
      assert hd(state.queue).rank == 0
    end
  end
end
