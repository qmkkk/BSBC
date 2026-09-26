# Public-release sanitization

The public tree was assembled from
`BSBC_SUBMISSION_CLEAN_20260926_FINAL_FIGURES_v2.zip` (SHA-256
`02358b95ffdcef9e2087dbb49a950e3ff66968065f144c441a29be003df43f19`).

The frozen numerical files were copied without changing numerical fields. The
only CSV content transformation removed the non-numerical `log` column from
`fig4b_deadline_all_points.csv`, because it contained private absolute host
paths.

- Original file SHA-256: `883075bd3f5fe4f66c19d537d42d88554f87e217346876d2f20d42d7ac61b9ba`
- Sanitized public file SHA-256: `5b6fd7f1c7ac89e8f587d276c4911793d7388605a9224d3d3be65af4f42dee78`

Excluded material includes manuscript drafts, reviewer/acceptance records,
historical and superseded results, internal reports, raw `.log` files, ELF and
objdump files, Vivado caches/checkpoints, simulation dumps, and the nested
source archive.

