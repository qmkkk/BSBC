#!/bin/bash
# Whole-core directed correctness regression.
# Fully self-contained: builds the core + the verification testbench with Verilator
# and runs the prebuilt firmware images (tb/whole_core/firmware/<test>/<test>.hex).
# No RISC-V toolchain and no external repository are required to RUN the regression
# (rebuilding the firmware from sources does require the RISC-V toolchain + BSP; see
#  correctness/README.md).
#
# Usage:  bash scripts/correctness/run_whole_core.sh                 # all tests
#         bash scripts/correctness/run_whole_core.sh <test> [<test>] # selected tests
# Relative paths only; can be invoked from any working directory.
set -u
PKG="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$PKG" || exit 99
OUT="$PKG/tb/run_out/whole_core"
mkdir -p "$OUT"

TB=tb
TBSRC="tb/whole_core/$TB/tb_top_verilator.sv \
       tb/whole_core/$TB/cv32e40p_tb_wrapper.sv \
       tb/whole_core/$TB/tb_riscv/riscv_rvalid_stall.sv \
       tb/whole_core/$TB/tb_riscv/riscv_gnt_stall.sv \
       tb/whole_core/$TB/mm_ram.sv \
       tb/whole_core/$TB/dp_ram.sv \
       tb/whole_core/$TB/bsbc_rvalid_delay.sv"

if [ ! -x "$OUT/Vtb_top_verilator" ]; then
  echo "building the whole-core verification target (Verilator)..."
  verilator --cc --sv --exe --Wno-lint --Wno-UNOPTFLAT --Wno-MODDUP \
    --top-module tb_top_verilator $TBSRC \
    -f rtl/cv32e40p_manifest_rel.flist bhv/cv32e40p_core_log.sv \
    tb/whole_core/$TB/tb_top_verilator.cpp \
    --Mdir "$OUT/cobj" -CFLAGS "-std=gnu++14 -O2" \
    -Wno-BLKANDNBLK -Wno-MULTIDRIVEN -Wno-COMBDLY > "$OUT/verilator_build.log" 2>&1
  RC=$?
  if [ "$RC" -ne 0 ]; then echo "FAIL: verilator build rc=$RC (see correctness/run_out/whole_core/verilator_build.log)"; exit 1; fi
  make -C "$OUT/cobj" -f Vtb_top_verilator.mk > "$OUT/make_build.log" 2>&1
  if [ $? -ne 0 ]; then echo "FAIL: make build (see correctness/run_out/whole_core/make_build.log)"; exit 1; fi
  cp "$OUT/cobj/Vtb_top_verilator" "$OUT/Vtb_top_verilator"
fi

if [ $# -gt 0 ]; then
  TESTS="$*"
else
  TESTS="$(cd tb/whole_core/firmware && ls -d */ | tr -d '/' | tr '\n' ' ')"
fi

FAILED=0
for T in $TESTS; do
  HEX="tb/whole_core/firmware/$T/$T.hex"
  if [ ! -f "$HEX" ]; then echo "  MISSING $HEX"; FAILED=1; continue; fi
  # Run from the package root with a RELATIVE firmware path: the upstream testbench
  # stores the +firmware string in a 128-byte vector, so a long absolute path is
  # unsafe, and the package must work from any extraction directory.  The
  # testbench side file it writes (memory_dump.bin) lands in the package root and
  # is ignored by scripts/verify_clean_package.py.
  ( cd "$PKG" && timeout 1800 "$OUT/Vtb_top_verilator" "+firmware=$HEX" ) > "$OUT/run_$T.log" 2>&1
  if grep -q "EXIT SUCCESS" "$OUT/run_$T.log" && ! grep -q "EXIT FAILURE" "$OUT/run_$T.log"; then
    RES="PASS"; printf "  %-22s %s\n" "$T" "$RES"
  else
    RES="FAIL"; FAILED=1; printf "  %-22s %s (see correctness/run_out/whole_core/run_%s.log)\n" "$T" "$RES" "$T"
  fi
done

echo "whole-core regression logs: tb/run_out/whole_core/"
if [ "$FAILED" -ne 0 ]; then echo "FAIL: whole-core regression"; exit 1; fi
echo "PASS: whole-core regression"
