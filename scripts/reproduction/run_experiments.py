#!/usr/bin/env python3
"""Run the recorded BSBC experiments from this package (relative paths only).

Subcommands:
    matrix      mechanism matrix (3 configs x exp_matrix.hex)
    c1          C1 phase-robustness (3 configs x 8 legacy C1 images)
    p234        P234 controlled workload (3 configs)
    deadline1   absolute-release deadline sweep-1 (T = 48/64/80/96)
    deadline2   absolute-release deadline sweep-2 (T = 144/176/208/256)
    all         everything above

Requirements: Verilator 5.032 + g++ (C++14-capable).  The firmware HEX files
are shipped, so no RISC-V toolchain is needed.  Logs go to
reproduce/work/runs/<tag>/<cfg>.log.  Expected runtime on a typical x86-64
host: builds ~2-4 min, matrix ~20 s, C1 ~2 min, P234 ~5 s, each deadline
sweep ~2 min.  Every run must print PASS plus EXIT SUCCESS in its log.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pkg_env as E  # noqa: E402

C1_IMAGES = ['v7_t5_c1_earlyn.hex', 'v7_t5_c1_earlyk.hex',
             'v7_t5_c1_midn.hex', 'v7_t5_c1_midk.hex',
             'v7_t5_c1_laten.hex', 'v7_t5_c1_latek.hex',
             'v7_t5_c1_rndn.hex', 'v7_t5_c1_rndk.hex']


def run_case(runner, exe, cfg, fw, extra, tag, required, forbidden):
    outdir = E.WORK / 'runs' / tag
    outdir.mkdir(parents=True, exist_ok=True)
    log = outdir / f'{cfg}.log'
    res = runner.run_one(exe, [f'+firmware=firmware/{fw}'] + extra,
                         E.WORK / 'configs' / cfg, log, 1800, required, forbidden)
    print(f'  {tag:18s} {cfg:6s} {"PASS" if res["passed"] else "FAIL"} '
          f'rc={res["exit_code"]} {res["seconds"]}s', flush=True)
    return res['passed']


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('what', nargs='+',
                    choices=['matrix', 'c1', 'p234', 'deadline1', 'deadline2', 'all'])
    args = ap.parse_args()
    if 'all' in args.what:
        args.what = ['matrix', 'c1', 'p234', 'deadline1', 'deadline2']

    E.WORK.mkdir(parents=True, exist_ok=True)
    E.prepare_work()
    runner = E.load_runner()

    print('building Verilator models (B0 / B1MIN / BSBC) ...', flush=True)
    exes = {}
    for cfg in E.CONFIGS:
        exe, rec = runner.build(E.WORK / 'configs' / cfg, E.WORK / 'build' / cfg,
                                E.ASSERTIONS[cfg], False)
        exes[cfg] = exe
        print(f'  build {cfg:6s} {rec["executable_sha256"][:16]}', flush=True)

    ok = True
    if 'matrix' in args.what:
        sy = E.nm_syms(E.FORMAL / 'firmware' / 'exp_matrix.nm')
        extra = ['+mon=1', f'+isr_pc={sy["exp_h"]:x}', f'+done_pc={sy["exp_mark"]:x}',
                 '+maxcycles=500000000']
        for cfg in E.CONFIGS:
            ok &= run_case(runner, exes[cfg], cfg, 'exp_matrix.hex', extra, 'matrix',
                           'EXP_MATRIX PASS', 'EXP_MATRIX FAIL')
    if 'c1' in args.what:
        for cfg in E.CONFIGS:
            for fw in C1_IMAGES:
                ok &= run_case(runner, exes[cfg], cfg, fw, ['+maxcycles=800000000'], 'c1',
                               'C1 PASS', 'C1 FAIL')
    if 'p234' in args.what:
        for cfg in E.CONFIGS:
            ok &= run_case(runner, exes[cfg], cfg, 'v7_t5_p234.hex', ['+maxcycles=100000000'],
                           'p234', 'P234 PASS', 'P234 FAIL')
    for sweep, prefix, periods in [('deadline1', 'dl_T', [48, 64, 80, 96]),
                                   ('deadline2', 'dlv2_T', [144, 176, 208, 256])]:
        if sweep not in args.what:
            continue
        for T in periods:
            for S in (0, 1):
                fw = f'{prefix}{T}_s{S}.hex'
                sy = E.nm_syms(E.DEADLINE / 'firmware' / fw.replace('.hex', '.nm'))
                extra = ['+mon=1', f'+isr_pc={sy["dl_h"]:x}', f'+done_pc={sy["dl_mark"]:x}',
                         '+maxcycles=20000000']
                for cfg in E.CONFIGS:
                    ok &= run_case(runner, exes[cfg], cfg, fw, extra, sweep, 'DL PASS', 'DL FAIL')

    print('REPRODUCTION', 'PASS' if ok else 'FAIL')
    print(f'logs: {E.WORK / "runs"}')
    print('next: python3 reproduce/sim/recompute_samples.py  (validates shipped logs vs CSVs)')
    return 0 if ok else 1


if __name__ == '__main__':
    raise SystemExit(main())
