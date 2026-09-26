# Third-party licensing

## CV32E40P-derived RTL

The baseline is OpenHW Group CV32E40P commit
`fcd59685681bc2b58e5805497b0c59df14eda810`. The files in `rtl/`, `bhv/`,
`sva/`, and `configs/*` retain upstream copyright/SPDX headers. The primary
upstream license is Solderpad Hardware License v0.51; a copy is at
`third_party/licenses/SOLDERPAD-0.51.txt`. Some individual upstream files use
Solderpad Hardware License v2.0; that license is preserved at
`third_party/licenses/SOLDERPAD-2.0.txt`.

## CORE-V-VERIF-derived testbench/BSP material

The whole-core testbench and firmware support material originate from the
OpenHW Group verification environment at local frozen commit
`3eb0dcfc321374a7a19ee3cab9e9db140a9f0717`. Original file-level notices are
retained. The upstream repository license is Solderpad Hardware License v2.0.

## BSBC modifications and research scripts

New BSBC control/retention logic, experiment automation, documentation, and
data organization are distributed under the repository `LICENSE`. The
Solderpad v0.51 text explicitly permits treating licensed work under Apache
License 2.0 at the licensee's option. File-level third-party notices take
precedence where present.

Dependencies named in upstream metadata (for example `fpnew`,
`common_cells`, and `tech_cells_generic`) are not vendored here. Their own
licenses apply when fetched separately.

