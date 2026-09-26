# BSBC final figure set (2026-09-26 visual freeze)

This directory is the authoritative Fig.1-Fig.6 artwork set for the submission package.
Older figure drafts are not included in this clean package.

## Final lineage

| Figure | Authoritative source revision | Role |
|---|---|---|
| Fig.1 | `BSBC_Fig1_Fig4_Revision_v9` | BSBC microarchitecture and execution control |
| Fig.2 | `BSBC_Fig1-3_Revision_v8` | C1 grouped response/recovery comparison |
| Fig.3 | `BSBC_Fig1-3_Revision_v8` | C1 response/recovery ECDF |
| Fig.4 | `BSBC_Fig1_Fig4_Revision_v9` | full absolute-release deadline sweep |
| Fig.5 | `BSBC_Fig5_Revision_v5` | Cross-interrupt BSBC execution topology |
| Fig.6 | `BSBC_Fig4-6_Revision_v1` | Request-aware reuse/commit + same-FU contention |

## Source-package SHA-256

- `BSBC_Fig1_Fig4_Revision_v9.zip`: `3eb298ad437fbc2c4212d5affa1df983ce055dfbed6b8fb4bd4acf8bb80c1241` (authoritative Fig.1 and Fig.4)
- `BSBC_Fig1-3_Revision_v8.zip`: `0a45b93ea302bb5291ae412aa55657513618a1af856e42e6905e12e4387e5de4` (authoritative Fig.2 and Fig.3)
- `BSBC_Fig4-6_Revision_v1.zip`: `371640c56907935198841472fd31bcbe7b622f5e73a36634a5cd9c5613f38b2c`
- `BSBC_Fig5_Revision_v5.zip`: `45e83b7351e326d507fee6178ba4d0c7c0a92489243dfc4efc5464b469d7b971`

## Final PDF SHA-256

- Fig.1: `bc83e3a44976546d906eadda4db38e7ab8fe6a663bbcd793b33269934a549d3c`
- Fig.2: `e568f667953311e80da5d48d16c34f7dddf6d258822896ef47c37c7a8344afda`
- Fig.3: `6cfa44f8cca08bba4a5c3cf47c65fec66c23a71fc383b54ef70f1af69d069232`
- Fig.4: `701b53429a4b3770277b70b9891467d5eaaeecbc399590461818047c535310be`
- Fig.5: `acd9b7cc6eaf36583a3e2e282ce19f102fb937e159a6efca5183187c95f57330`
- Fig.6: `036c42623fa93192681d7dce12b8b64d21cb7c0d0220dbbef63b7d6d1e6003d6`

Each `FigN/` directory contains only the final `figure_N.py`, `figure_N.svg`, `figure_N.pdf`, and `figure_N.png` artifacts. Fig.6 additionally includes its required `scripts/drawing.py` helper. `final_data/` is a self-contained copy of the frozen plotting inputs needed by the scripts.
