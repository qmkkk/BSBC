# correctness/whole_core/tb/ — verification testbench

These files are copied **verbatim** from the CORE-V-VERIF CV32E40P verification environment
(`cv32e40p/tb/core/`). They are included so that the whole-core correctness regression can be
built and run from this package alone.

| file | role |
|---|---|
| `tb_top_verilator.sv` | top-level Verilator testbench (DRAM model, exit oracle, `+firmware=`) |
| `cv32e40p_tb_wrapper.sv` | instantiates the core under test and the memory model |
| `mm_ram.sv` | memory model + the timer peripheral used to inject IRQs (`0x1500_0000` mask, `0x1500_0004` delay) |
| `dp_ram.sv` | dual-port RAM used by `mm_ram` |
| `tb_riscv/riscv_gnt_stall.sv`, `tb_riscv/riscv_rvalid_stall.sv` | bus stall helpers used by the testbench |
| `tb_top_verilator.cpp` | Verilator harness (clock, reset, `$dumpvars` handling, exit code) |

Notes
- The Verilator command line used here is the one from the CORE-V-VERIF `veri-test` flow (same
  flags, same file order), only with package-relative paths; see
  `scripts/correctness/run_whole_core.sh`.
- The core under test is taken from this package (`rtl/` + `bhv/`), not from any external tree.
- Passing `+firmware=<path.hex>` loads a firmware image; the testbench prints
  `EXIT SUCCESS` / `EXIT FAILURE` with the firmware's exit value.
- `tb_top_verilator.cpp.bak_*` and other scratch files of the original tree are intentionally not
  included.
- These files are third-party verification code (CORE-V-VERIF, OpenHW Group / ETH Zurich,
  Solderpad / Apache-2.0 style licences as stated in their file headers); they are included only
  to make the correctness runs reproducible. They are hash-listed in `MANIFEST.sha256`.
