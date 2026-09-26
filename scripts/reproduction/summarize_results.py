#!/usr/bin/env python3
"""Print the frozen BSBC values cited by the manuscript."""
from __future__ import annotations

import csv
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def read(relative: str):
    with (ROOT / relative).open(newline="", encoding="utf-8-sig") as handle:
        return list(csv.DictReader(handle))


def main() -> int:
    c1 = read("results/c1/fig3_c1_pooled_groups.csv")
    print("C1 pooled p50 (latency/recovery)")
    for row in c1:
        if row["isr_div"] == "False":
            print(f"  {row['config']:6s} {row['lat_p50']:>3s}/{row['resume_p50']:<3s} cycles")

    print("P234 total cycles")
    for row in read("results/p234/p234_summary.csv"):
        print(f"  {row['config']:6s} {int(row['total_cycles']):,}")

    deadline = read("results/deadline/deadline_all_points.csv")
    print("Deadline miss counts")
    for period, scenario in (("176", "0"), ("208", "1")):
        values = [r for r in deadline if r["T"] == period and r["scen"] == scenario]
        values.sort(key=lambda r: ("B0", "B1MIN", "BSBC").index(r["config"]))
        print(f"  T={period} S{scenario}: " + "/".join(r["miss_count"] for r in values))

    print("FPGA LUT/FF/WNS")
    for row in read("results/fpga/table_ppa.csv"):
        print(f"  {row['configuration']:6s} {row['LUT']}/{row['FF']}  WNS={row['route_WNS_ns']} ns")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

