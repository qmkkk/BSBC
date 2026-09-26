# Paper result map

| Paper item | Public data/source |
|---|---|
| Mechanism cases and fallback boundary | `results/mechanism/matrix_summary.csv`, `table_mechanism_key_points.csv` |
| Fig. 2 grouped response/recovery | `results/c1/fig3_c1_rounds.csv`, `fig3_grouped_stats_ready.csv` |
| Fig. 3 event-level ECDF | `results/c1/fig3_c1_rounds.csv` (24,000 events) |
| P234 repeated-interrupt workload | `results/p234/p234_summary.csv` |
| Fig. 4 deadline sweep summary | `results/deadline/deadline_all_points.csv` (48 points) |
| Fig. 4 per-job evidence | `deadline_sweep1_jobs.csv` and `deadline_sweep2_jobs.csv` (9,600 jobs total) |
| FPGA LUT/FF/WNS/TNS | `results/fpga/table_ppa.csv` and `results/fpga/raw_reports/*` |
| Fig. 1–6 rendering source | `figures/Fig1` through `figures/Fig6` |

`figures/final_data/` contains the plotting inputs with the filenames expected
by the frozen figure scripts. Duplicate numerical copies are retained only
where required to run those scripts without editing their accepted source.

