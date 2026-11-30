# Arithmetic across an interrupt

These three views follow a division through a bank switch, a square root through a checkpoint, and a retained request through its return handshake. The first two illustrate follow-on designs. The third maps to the CV32E40P implementation distributed in this repository.

## Divider ownership across a bank switch

![Five ownership snapshots above the banked-register and divider datapath](01_post_boundary_divider.svg)

On the RTOSUnit-based design, the interrupted task keeps ownership of its pending destination. The divider can finish and write that destination in the inactive bank. A competing divider request triggers the save path. The upper strip follows ownership over time. The lower schematic shows the destination, checkpoint and writeback paths.

## Recovering the square-root remainder

![Checkpoint allocation at 53 phase cuts and aligned partial products used to recover low remainder bits](02_sqrt_frame.svg)

For the 106-bit radicand with 52 known low zeros, each legal cut uses 55 payload bits and a six-bit phase tag. The left panel shows how the payload is divided among the partial root, high remainder and unconsumed input. The right panel aligns the four partial products used for low-bit recovery. At cut 40, the example joins 15 stored remainder bits to 26 recovered bits.

## Matching and consuming a retained divider result

![Four parallel request comparisons, result selection and consume gates next to two interrupt traces](03_retained_request.svg)

The saved PC, operation and operands contribute 98 identity bits. A qualifying match can select a saved result while the execution stage is stalled. Releasing the slot requires acceptance. In the illustrated retain episode, capture occurs 31 cycles after IRQ assertion and consumption occurs at cycle 51. In the separate rival-DIV episode, the slot is abandoned at cycle 27. The corresponding RTL signals are `bg_same`, `bg_result_sel`, `bg_consume_armed` and `bg_consume`. [ALU implementation](../../rtl/cv32e40p_alu.sv)

The frozen release data and its original six figures are indexed in the [results map](../../docs/results-map.md).
