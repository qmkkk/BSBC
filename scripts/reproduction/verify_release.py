#!/usr/bin/env python3
"""Fast structural and frozen-result checks for the public BSBC release."""
from __future__ import annotations

import csv
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
IGNORED_DIRS = {".git", ".venv", "venv", "__pycache__", "build", "work", "run_out", "obj_dir", "cobj_dir", "matplotlib_cache"}
IGNORED_FILES = {"support-package-MANIFEST.sha256", "support-package-PROVENANCE.json"}
TEXT_SUFFIXES = {".md", ".txt", ".py", ".sh", ".tcl", ".csv", ".json", ".yml", ".yaml", ".sv", ".svh", ".v", ".cpp", ".c", ".S", ".flist", ".xdc", ".cff"}
FORBIDDEN_SUFFIXES = {".log", ".jou", ".vcd", ".wlf", ".elf", ".objdump", ".pyc", ".dcp", ".bit"}
PRIVATE_PATTERNS = [
    re.compile(r"/home/k/"),
    re.compile(r"/(?:mnt/)?[a-z]/paper_project", re.I),
    re.compile(r"[A-Za-z]:\\(?:paper_project|Users\\k)", re.I),
    re.compile(r"[A-Za-z]:\\\\(?:paper_project|Users\\\\k)", re.I),
]


def rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8-sig") as handle:
        return list(csv.DictReader(handle))


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(f"FAIL: {message}")


def main() -> int:
    files = [
        p for p in ROOT.rglob("*")
        if p.is_file()
        and p.name not in IGNORED_FILES
        and not (set(p.relative_to(ROOT).parts) & IGNORED_DIRS)
    ]
    bad = [p.relative_to(ROOT) for p in files if p.suffix.lower() in FORBIDDEN_SUFFIXES]
    require(not bad, f"forbidden generated files: {bad[:8]}")

    leaks = []
    for path in files:
        if path.resolve() == Path(__file__).resolve():
            continue
        if path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        if any(pattern.search(text) for pattern in PRIVATE_PATTERNS):
            leaks.append(path.relative_to(ROOT))
    require(not leaks, f"private absolute paths: {leaks[:8]}")

    c1 = rows(ROOT / "results/c1/fig3_c1_rounds.csv")
    require(len(c1) == 24000, f"C1 row count {len(c1)} != 24000")
    pooled = rows(ROOT / "results/c1/fig3_c1_pooled_groups.csv")
    no_div = {r["config"]: (int(r["lat_p50"]), int(r["resume_p50"])) for r in pooled if r["isr_div"] == "False"}
    require(no_div == {"B0": (54, 60), "B1MIN": (43, 88), "BSBC": (42, 61)}, f"C1 medians changed: {no_div}")

    p234 = rows(ROOT / "results/p234/p234_summary.csv")
    totals = {r["config"]: int(r["total_cycles"]) for r in p234}
    require(totals == {"B0": 33606, "B1MIN": 38606, "BSBC": 33206}, f"P234 totals changed: {totals}")

    d1 = rows(ROOT / "results/deadline/deadline_sweep1_jobs.csv")
    d2 = rows(ROOT / "results/deadline/deadline_sweep2_jobs.csv")
    require(len(d1) + len(d2) == 9600, f"deadline job count {len(d1) + len(d2)} != 9600")
    summary = rows(ROOT / "results/deadline/deadline_all_points.csv")
    require(len(summary) == 48 and "log" not in summary[0], "deadline summary shape/sanitization mismatch")
    key = {(r["config"], r["T"], r["scen"]): int(r["miss_count"]) for r in summary}
    require([key[(c, "176", "0")] for c in ("B0", "B1MIN", "BSBC")] == [195, 198, 0], "T176/S0 values changed")
    require([key[(c, "208", "1")] for c in ("B0", "B1MIN", "BSBC")] == [197, 199, 187], "T208/S1 values changed")

    ppa = rows(ROOT / "results/fpga/table_ppa.csv")
    got = {r["configuration"]: (int(r["LUT"]), int(r["FF"]), float(r["route_WNS_ns"])) for r in ppa}
    require(got == {"B0": (4572, 2141, 0.314), "B1MIN": (4390, 2169, 0.162), "BSBC": (4800, 2299, 0.285)}, f"PPA values changed: {got}")

    for name in ("B0", "B1MIN", "BSBC"):
        require((ROOT / "configs" / name / "rtl").is_dir(), f"missing configuration {name}")
    require((ROOT / "third_party/licenses/SOLDERPAD-0.51.txt").is_file(), "missing SHL-0.51")
    require((ROOT / "third_party/licenses/SOLDERPAD-2.0.txt").is_file(), "missing SHL-2.0")
    print(f"PASS: {len(files)} files; C1=24000 events; deadline=9600 jobs; frozen key values intact")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
