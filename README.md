# BSBC

BSBC (**Bounded Single-FU Background Continuation**) is an RTL mechanism that lets an interrupted long-latency integer division continue in the background on a single shared divider. A completed result may be retained and reused after `mret` when request identity and eligibility still match. A mismatch, conflicting divider request, or exhausted retention opportunity falls back to architecturally correct recomputation.

This repository is the public artifact for:

> **BSBC: Bounded Single-FU Background Continuation for Long-Latency Division Across Interrupts in RISC-V Processors**

The implementation is evaluated on a frozen CV32E40P RTL baseline. The repository contains the three configurations used in the paper, directed correctness tests, experiment drivers, frozen event/job-level data, routed FPGA reports, and the source used to render Figs. 1–6.

The [illustrated architecture guide](figures/architecture/README.md) covers divider ownership on a banked core, square-root checkpoint recovery, and the return handshake in the released BSBC implementation.

## What is included

| Path | Contents |
|---|---|
| `rtl/`, `bhv/`, `sva/` | Final BSBC RTL snapshot and supporting CV32E40P files |
| `configs/B0` | Drain-before-interrupt baseline |
| `configs/B1MIN` | Abort-and-replay baseline |
| `configs/BSBC` | Background continuation with retained-result reuse |
| `patches/` | Final candidate diffs against B0 and the previous candidate |
| `tb/unit/` | Directed ALU/EX tests for completion, detach/capture/consume, identity, mismatch/fallback, contention/abandon, and negative-oracle checks |
| `tb/whole_core/` | Whole-core Verilator testbench and prebuilt firmware images |
| `experiments/` | Package-relative simulation and Vivado drivers plus analysis helpers |
| `results/` | Authoritative frozen CSVs and FPGA reports used by the paper |
| `figures/` | Fig. 1–6 source and frozen PDF/SVG/PNG outputs |
| `docs/reproduction.md` | Copyable reproduction workflow |
| `docs/results-map.md` | Paper result to public file mapping |
| `provenance/` | Source-package identity, sanitization record, tool versions, and release hashes |

## Frozen paper results

The public data reproduce the current manuscript values:

- C1 pooled median interrupt-entry cycles, B0/B1-min/BSBC: **54 / 43 / 42**.
- C1 pooled median recovery cycles: **60 / 88 / 61**.
- P234 200-round totals: **33,606 / 38,606 / 33,206 cycles**.
- Fixed-release deadline, `T=176`, S0: **195 / 198 / 0 misses out of 200**.
- Fixed-release deadline, `T=208`, S1: **197 / 199 / 187 misses out of 200**.
- Routed FPGA LUT/FF: **4572/2141, 4390/2169, 4800/2299**.
- Routed WNS at the common 16.5-ns constraint: **+0.314 / +0.162 / +0.285 ns**.

These are measured results for the stated setup, not worst-case response-time proofs or ASIC area claims. Vivado power reports are vectorless estimates and are not presented as measured power.

## Quick start

The recorded environment used Ubuntu 26.04.1 LTS, Verilator 5.032, GNU Make 4.4.1, host GCC 15.2.0, and Python 3.10.21 for experiment automation. Firmware was built with RISC-V GCC 13.2.0; prebuilt HEX images are included, so the RISC-V compiler is not required for the default simulations.

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

make verify
make correctness-unit
make correctness-whole
```

Run the paper workloads with prebuilt firmware:

```bash
make c1
make p234
make deadline
```

Regenerate figures from the frozen CSVs:

```bash
make figures
```

The full experiment set is longer-running:

```bash
python3 scripts/reproduction/run_experiments.py all
```

See [`docs/reproduction.md`](docs/reproduction.md) for prerequisites, runtime expectations, FPGA reproduction, and output locations.

## Scope and limitations

The evaluated system is a single bare-metal CV32E40P core with one integer divider, RV32IMC plus Zicsr/Zifencei, ILP32, and one machine-timer interrupt channel. No OS, nested-interrupt, debug, APU, or FPU claim is made. Aggressive same-divider contention can cause BSBC to abandon the retained operation and fall back to recomputation; the public data include this boundary case.

## Licensing

The CV32E40P-derived hardware is distributed with its original copyright headers under the Solderpad Hardware License v0.51, with some upstream files carrying Solderpad v2.0 headers. Verification components retain their upstream notices. See [`THIRD_PARTY.md`](THIRD_PARTY.md) and `third_party/licenses/`. No third-party RTL has been relicensed as MIT.

## Citation

Citation metadata is in [`CITATION.cff`](CITATION.cff). No DOI is listed because one has not yet been assigned.

