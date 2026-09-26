# rtl/ — RTL snapshot of the frozen candidate

## Content

```text
rtl/                     CV32E40P RTL (verbatim from the authoritative commit)
rtl/include/             SystemVerilog packages (cv32e40p_pkg, apu_core_pkg, fpu_pkg, ...)
rtl/docs/                NOT included (documentation only, not needed to build)
bhv/                     behaviour models: sim clock gate, wrapper, tracer, core log
sva/                     assertions referenced by the file list
cv32e40p_manifest.flist          original manifest (uses ${DESIGN_RTL_DIR})
cv32e40p_manifest_rel.flist      package-relative manifest used by every script here
LICENSE                  Solderpad Hardware Licence (upstream)
README.md                upstream project README (verbatim)
Bender.yml, src_files.yml        upstream file-structure descriptors
COPYRIGHT/PROVENANCE     see the headers of each file; upstream CV32E40P (OpenHW Group / ETH Zurich)
```

## Authoritative commit

```text
0cee7b957a7cb044cbbab697d43ddc3591d6f10e   (branch bsbc-final, clean worktree)
baseline: fcd5968                          (upstream CV32E40P, untouched)
previous candidate: 9a4744f                (Golden-v3 freeze)
```

Hash list of every vendored file: `provenance/rtl_sha256.txt`.

## Which files differ from the previous candidate (`9a4744f` → `0cee7b9`)

```text
rtl/cv32e40p_alu.sv            B1 final-round fix: bg_same additionally requires the base
                               trap level (bg_ntrap_q == 1) so a re-trap pending above the
                               base level makes a same-PC EX DIV/REM an ordinary request
```

All other files are unchanged since `9a4744f` (the whole BSBC implementation differs from B0 as
described by `patches/final_vs_B0.diff`; the Golden-v3 round's changes are part of that diff).

## Which files differ from the upstream baseline

Only the BSBC mechanism files (see `patches/final_vs_B0.diff`):

```text
rtl/cv32e40p_alu.sv            episode FSM, retained-slot data path, flow control, exports
rtl/cv32e40p_controller.sv     identity-based detach decision, mret/xret/trap-entry bookkeeping
rtl/cv32e40p_ex_stage.sv       abort-cycle write-back suppression, acceptance-gated DIV commit
rtl/cv32e40p_core.sv           wiring
rtl/cv32e40p_id_stage.sv       EX PC latching, signal pass-through
rtl/cv32e40p_cs_registers.sv   minstret correction for a detached execution
```

`rtl/cv32e40p_alu_div.sv` is **unmodified** with respect to the baseline (the serial divider keeps
its original FSM; the mechanism adds only status/abort plumbing through the ALU wrapper).

## Integrity binding

`provenance/rtl_sha256.txt` lists the SHA256 of every `.sv`, `.svh` and `.flist` file under
`rtl/`, `bhv/` and `sva/`. `scripts/verify_clean_package.py` recomputes them and fails on any
mismatch. Because of that binding, the vendored upstream files are **not** subject to the
stale-text scan (their comments are upstream content and must not be edited); the binding is the
stronger check for them.

`rtl/README.md` (this file) is package-authored and is not part of `rtl_sha256.txt`.

## Building / linting from this directory

Everything is relative to the package root (one level up from here):

```bash
bash scripts/lint/lint_core.sh     # full core elaboration + lint
bash scripts/lint/lint_alu.sh      # BSBC ALU only
bash scripts/build/build_core.sh   # build core + testbench (correctness target)
```

`cv32e40p_manifest_rel.flist` is a literal path rewrite of the original manifest
(`${DESIGN_RTL_DIR}` → `rtl`, `${DESIGN_RTL_DIR}/..` → package root), so no environment variable
must be set and no absolute path is needed. The original manifest is kept alongside it for
comparison.
