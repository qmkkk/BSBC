# Frozen configurations

- `B0`: original drain-before-interrupt behavior.
- `B1MIN`: minimal abort-and-replay behavior.
- `BSBC`: background continuation plus retained-result reuse.

Each directory is the exact self-contained snapshot used by the frozen
experiments and includes RTL, behavioral support, SVA, whole-core TB, and the
claim-probe firmware image. The final candidate is also exposed at repository
root (`rtl/`, `bhv/`, and `sva/`) for the unit and whole-core correctness
scripts. `patches/final_vs_B0.diff` records the complete candidate delta.

