# Scaling Ideas

## Problem
Single GenServer bottleneck - gets slow with lots of users

## Solution
Split users by rank into partitions

```
rank 0-999    → Partition 0
rank 1000-1999 → Partition 1
rank 2000-2999 → Partition 2
etc...
```

## Architecture

```
Request
  ↓
QueueManager (router)
  ↓
PartitionSupervisor
  ↓
┌──────┼──────┐
P0    P1    P2 ...
```

Each partition = separate GenServer + ETS table

## Edge Case
What if rank 990 and rank 1010 should match?
(different partitions but only 20 apart)

**Fix:** Coordinator checks boundaries periodically

## Testing
- Created 2 partitions (0-999, 1000-1999)
- Tested cross-partition: rank 990 + 1010 ✓
- All existing tests still pass

## Results
- Distributes load across processes
- Scales better with many users
- Coordinator handles edge cases
