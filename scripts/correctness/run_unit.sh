#!/bin/bash
# ALU/EX-level unit correctness regression with strict per-bench oracles
# (final-round M2/H1 discipline).  Self-contained: needs only Verilator + a
# C++ compiler; relative paths only; any working directory.
#
# Main benches (15): exit code 0 AND completion marker AND no "  FAIL" AND no
# %Error/Fatal/TIMEOUT.  Negative probes (3): must exit non-zero AND print
# NEG_VIOLATION_DETECTED.  Any failure -> the script exits non-zero.
set -u
PKG="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$PKG" || exit 99
OUT="$PKG/tb/run_out/unit"
mkdir -p "$OUT"

RTL_ALU="rtl/include/cv32e40p_pkg.sv rtl/include/cv32e40p_apu_core_pkg.sv rtl/include/cv32e40p_fpu_pkg.sv \
     rtl/cv32e40p_ff_one.sv rtl/cv32e40p_popcnt.sv rtl/cv32e40p_alu_div.sv rtl/cv32e40p_alu.sv"
RTL_EX="rtl/include/cv32e40p_pkg.sv rtl/include/cv32e40p_apu_core_pkg.sv rtl/include/cv32e40p_fpu_pkg.sv \
     rtl/cv32e40p_ff_one.sv rtl/cv32e40p_popcnt.sv rtl/cv32e40p_alu_div.sv rtl/cv32e40p_alu.sv \
     rtl/cv32e40p_mult.sv rtl/cv32e40p_ex_stage.sv"

FAILED=0

run_main () {
  local TBX=$1 MARK=$2 RTL="$3"
  local SRC="tb/unit/$TBX.sv"
  if [ ! -f "$SRC" ]; then echo "MISSING $SRC"; FAILED=1; return; fi
  verilator --binary --timing -Wno-fatal -Wno-TIMESCALEMOD --top-module "$TBX" \
    --Mdir "$OUT/obj_$TBX" $RTL "$SRC" > "$OUT/build_$TBX.log" 2>&1
  if [ $? -ne 0 ]; then echo "BUILD FAIL $TBX (see $OUT/build_$TBX.log)"; FAILED=1; return; fi
  "$OUT/obj_$TBX/V$TBX" > "$OUT/run_$TBX.log" 2>&1
  local RC=$?
  local OK=1
  [ $RC -eq 0 ] || OK=0
  grep -q "$MARK" "$OUT/run_$TBX.log" || OK=0
  grep -q '  FAIL' "$OUT/run_$TBX.log" && OK=0
  grep -qE '%Error|Fatal|TIMEOUT' "$OUT/run_$TBX.log" && OK=0
  if [ $OK -eq 1 ]; then printf "  %-24s rc=%-3s PASS\n" "$TBX" "$RC";
  else printf "  %-24s rc=%-3s FAIL\n" "$TBX" "$RC"; FAILED=1; fi
}

run_neg () {
  local TBX=$1 RTL="$2"
  local SRC="tb/unit/$TBX.sv"
  if [ ! -f "$SRC" ]; then echo "MISSING $SRC"; FAILED=1; return; fi
  verilator --binary --timing -Wno-fatal -Wno-TIMESCALEMOD --top-module "$TBX" \
    --Mdir "$OUT/obj_$TBX" $RTL "$SRC" > "$OUT/build_$TBX.log" 2>&1
  if [ $? -ne 0 ]; then echo "BUILD FAIL $TBX"; FAILED=1; return; fi
  "$OUT/obj_$TBX/V$TBX" > "$OUT/run_$TBX.log" 2>&1
  local RC=$?
  if [ $RC -ne 0 ] && grep -q "NEG_VIOLATION_DETECTED" "$OUT/run_$TBX.log"; then
    printf "  %-24s rc=%-3s NEG-EXPECTED-FAIL\n" "$TBX" "$RC"
  else
    printf "  %-24s rc=%-3s FAIL (negative probe did not detect)\n" "$TBX" "$RC"
    FAILED=1
  fi
}

echo "############ main benches (strict oracles) ############"
run_main tb_bsbc_r12            "R12_UNIT_PASS"            "$RTL_ALU"
run_main tb_bsbc_commit         "GOLDEN_V3_COMMIT_PASS"    "$RTL_EX"
run_main tb_alias_after_retrap  "ALIAS_AFTER_RETRAP_PASS"  "$RTL_ALU"
run_main tb_m1_consume_overflow "M1_CONSUME_OVERFLOW_PASS" "$RTL_ALU"
run_main tb_random_episode      "RANDOM_EPISODE_PASS"      "$RTL_ALU"
run_main tb_r03_inner           "R03_INNER PASS"           "$RTL_ALU"
run_main tb_r03p_v3             "R03P_V3_PASS"             "$RTL_ALU"
run_main tb_r03v2_v2            "A_MRET_SAMEPC"            "$RTL_ALU"
run_main tb_original_alu        "ORIGINAL_ALU_PASS"        "$RTL_ALU"
run_main tb_consume2            "CONSUME2 PASS"            "$RTL_ALU"
run_main tb_b2_probe           "B2_PROBE_PASS"            "$RTL_ALU"
run_main tb_b2_late_mismatch   "B2_LATE_MISMATCH_PASS"    "$RTL_ALU"
run_main tb_b2_mismatch_matrix "B2_MISMATCH_MATRIX_PASS"  "$RTL_ALU"
run_main tb_s1_identity        "S1_IDENTITY_PASS"         "$RTL_ALU"
run_main tb_s2_owner            "S2_OWNER_PASS"            "$RTL_ALU"

echo "############ negative probes (must FAIL) ############"
run_neg tb_neg_wrongval          "$RTL_ALU"
run_neg tb_neg_nocompletion      "$RTL_ALU"
run_neg tb_neg_printpass_fatal   "$RTL_ALU"

echo "unit regression logs: $OUT"
if [ "$FAILED" -ne 0 ]; then echo "FAIL: unit regression"; exit 1; fi
echo "PASS: unit regression (15 benches + 3 negative probes)"
