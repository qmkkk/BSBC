#!/usr/bin/env python3
"""Reproduce the FPGA PPA flow (OOC synthesis + 16.5 ns routed implementation)
for the three frozen configurations, using only files inside this package.

Requires Vivado on the host (flow recorded with Vivado 2026.1; part
xc7a100tcsg324-1).  It cannot run on a WSL-only machine without Vivado and is
NOT part of the default smoke verification - the packaged reports under
experiments/formal/ppa/ are the recorded evidence.  Runtime: roughly 5-15
minutes per configuration plus ~2 minutes of routing.

Usage:
    python3 reproduce/ppa/run_ppa_pkg.py [B0 B1MIN BSBC]
    VIVADO=/path/to/vivado python3 reproduce/ppa/run_ppa_pkg.py
"""
from __future__ import annotations

import hashlib
import json
import os
import posixpath
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

PKG = Path(__file__).resolve().parents[3]
FROZEN = PKG
WORK = PKG / 'build' / 'ppa'
TCL = Path(__file__).resolve().parent / 'synth_ooc.tcl'
PART = 'xc7a100tcsg324-1'
CONFIGS = ['B0', 'B1MIN', 'BSBC']


def find_vivado() -> Path:
    cand = os.environ.get('VIVADO')
    if cand and Path(cand).is_file():
        return Path(cand)
    for name in ('vivado.bat', 'vivado'):
        p = shutil.which(name)
        if p:
            return Path(p)
    raise SystemExit('Vivado not found on PATH; set VIVADO=/path/to/vivado(.bat)')


def snapshot(cfg: str, out: Path):
    """Copy the packaged RTL into a local snapshot and write the flist."""
    root = FROZEN / 'configs' / cfg
    rel_files = []
    for ln in (root / 'rtl' / 'cv32e40p_manifest_rel.flist').read_text().splitlines():
        ln = ln.strip()
        if not ln or ln.startswith('//') or ln.startswith('+incdir+'):
            continue
        rel = posixpath.normpath(ln)
        if rel.startswith('rtl/') or rel.endswith('cv32e40p_sim_clock_gate.sv'):
            rel_files.append(rel)
    snap = out / 'rtl_snapshot'
    hashes = {}
    for rel in rel_files:
        data = (root / rel).read_bytes()
        dst = snap / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(data)
        hashes[rel] = hashlib.sha256(data).hexdigest()
    flist = out / 'cv32.flist'
    with flist.open('w', newline='\n') as f:
        f.write('\n'.join((snap / r).resolve().as_posix() for r in rel_files) + '\n')
    return flist, hashes


def grab(pat, txt):
    m = re.search(pat, txt)
    return m.group(1) if m else None


def timing_values(txt: str):
    """(WNS, TNS, failing endpoints) from the first routed timing summary table."""
    lines = txt.splitlines()
    for i, ln in enumerate(lines):
        if 'WNS(ns)' in ln and 'TNS(ns)' in ln:
            for j in range(i + 1, min(len(lines), i + 6)):
                m = re.match(r'\s*(-?\d+\.\d+)\s+(-?\d+\.\d+)\s+(\d+)\s+(\d+)', lines[j])
                if m:
                    return float(m.group(1)), float(m.group(2)), int(m.group(3))
    return None, None, None


def main() -> int:
    cfgs = sys.argv[1:] or CONFIGS
    vivado = find_vivado()
    print('vivado:', vivado)
    summary = {}
    for cfg in cfgs:
        out = WORK / cfg
        out.mkdir(parents=True, exist_ok=True)
        flist, hashes = snapshot(cfg, out)
        (out / 'source_hashes.json').write_text(json.dumps(hashes, indent=1, sort_keys=True))
        xdc = out / 'cv32_synth_5ns.xdc'
        with xdc.open('w', newline='\n') as f:
            f.write('create_clock -period 5.0 -name clk [get_ports clk_i]\n')
        t0 = time.time()
        with (out / 'synth_ooc.log').open('w', errors='replace') as log:
            r = subprocess.run([str(vivado), '-mode', 'batch', '-nolog', '-nojournal',
                                '-source', str(TCL), '-tclargs', str(flist), 'cv32e40p_core',
                                PART, str(xdc)], stdout=log, stderr=subprocess.STDOUT, timeout=5400)
        text = (out / 'synth_ooc.log').read_text(errors='replace')
        synth_ok = r.returncode == 0 and '=== CV32_SYNTH_SYNTH_DONE' in text
        print(f'{cfg}: synth rc={r.returncode} ok={synth_ok} ({time.time()-t0:.0f}s)')
        if not synth_ok:
            summary[cfg] = {'synth_ok': False, 'rc': r.returncode}
            continue
        xdc165 = out / 'cv32_165ns.xdc'
        with xdc165.open('w', newline='\n') as f:
            f.write('create_clock -period 16.5 -name clk [get_ports clk_i]\n')
        tcl = out / 'impl165.tcl'
        with tcl.open('w', newline='\n') as f:
            f.write(f"open_checkpoint {(out / 'synth.dcp').as_posix()}\n"
                    f"read_xdc {xdc165.as_posix()}\nopt_design\nplace_design\nroute_design\n"
                    f"report_timing_summary -delay_type max -file {(out / 'timing_route.rpt').as_posix()}\n"
                    f"report_utilization -file {(out / 'util_route.rpt').as_posix()}\n"
                    f"report_power -file {(out / 'power_route.rpt').as_posix()}\n"
                    f"write_checkpoint -force {(out / 'impl.dcp').as_posix()}\nreturn 0\n")
        t0 = time.time()
        with (out / 'impl165.log').open('w', errors='replace') as log:
            r2 = subprocess.run([str(vivado), '-mode', 'batch', '-nolog', '-nojournal',
                                 '-source', str(tcl)], stdout=log, stderr=subprocess.STDOUT, timeout=5400)
        print(f'{cfg}: route rc={r2.returncode} ({time.time()-t0:.0f}s)')
        util = (out / 'util_route.rpt').read_text(errors='replace') if (out / 'util_route.rpt').is_file() else ''
        timing = (out / 'timing_route.rpt').read_text(errors='replace') if (out / 'timing_route.rpt').is_file() else ''
        power = (out / 'power_route.rpt').read_text(errors='replace') if (out / 'power_route.rpt').is_file() else ''
        wns, tns, _failing = timing_values(timing)
        summary[cfg] = {
            'synth_ok': synth_ok, 'impl_ok': r2.returncode == 0,
            'lut': int(grab(r'Slice LUTs\*?\s*\|\s*(\d+)', util)) if grab(r'Slice LUTs\*?\s*\|\s*(\d+)', util) else None,
            'ff': int(grab(r'Slice Registers\s*\|\s*(\d+)', util)) if grab(r'Slice Registers\s*\|\s*(\d+)', util) else None,
            'route_wns_ns': wns, 'route_tns_ns': tns,
            'power_total_w': float(grab(r'Total On-Chip Power \(W\)\s*\|\s*([\d.]+)', power)) if grab(r'Total On-Chip Power \(W\)\s*\|\s*([\d.]+)', power) else None,
            'part': PART, 'period_ns': 16.5}
    WORK.mkdir(parents=True, exist_ok=True)
    (WORK / 'ppa_summary.json').write_text(json.dumps(summary, indent=1))
    print(json.dumps(summary, indent=1))
    print('compare with experiments/formal/results/table_ppa_frozen.csv')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
