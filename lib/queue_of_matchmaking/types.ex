defmodule QueueOfMatchmaking.Types do
  @moduledoc """
  Type definitions for the matchmaking queue system.
  """

  defmodule QueueRequest do
    @moduledoc """
    Represents a user's request to join the matchmaking queue.
    """
    @enforce_keys [:user_id, :rank, :inserted_at]
    defstruct [:user_id, :rank, :inserted_at]

    @type t :: %__MODULE__{
            user_id: String.t(),
            rank: non_neg_integer(),
            inserted_at: DateTime.t()
          }
  end

  defmodule MatchedUser do
    @moduledoc """
    Represents a user in a matched pair.
    """
    @enforce_keys [:user_id, :user_rank]
    defstruct [:user_id, :user_rank]

    @type t :: %__MODULE__{
            user_id: String.t(),
            user_rank: non_neg_integer()
          }
  end

  defmodule MatchedPair do
    @moduledoc """
    Represents a pair of matched users.
    """
    @enforce_keys [:users]
    defstruct [:users]

    @type t :: %__MODULE__{
            users: [MatchedUser.t()]
          }
  end
end
