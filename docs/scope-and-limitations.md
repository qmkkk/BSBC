# Scope and limitations

BSBC was evaluated on a single bare-metal CV32E40P core with one iterative
integer divider. The configured ISA is RV32IMC plus Zicsr/Zifencei and the
software ABI is ILP32. Experiments use one machine-timer interrupt channel.

The evidence supports functional behavior and measured latency/resource
results for the supplied workloads and tool flow. It does not establish a
formal WCET/WCRT bound, general OS behavior, arbitrary nested interrupts,
multi-core behavior, ASIC area, or measured silicon power.

The retained result is reused only when the request identity and eligibility
checks match. A mismatch or conflict falls back to normal recomputation.
Aggressive same-divider contention is an explicit boundary: BSBC may abandon
the background operation, preserving correctness without promising a latency
gain.

