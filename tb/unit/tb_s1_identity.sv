`timescale 1ns/1ps
// ===========================================================================
// tb_s1_identity: S1 request-identity edge cases with an oracle independent
// of DUT-internal signals.
//
// Covered boundaries (S1 cross-timing E11/E12/E13/E14):
//   - by-zero  DIVU(dividend, 0): equivalent re-execution must CONSUME the
//     retained result (LoadEn count stays 1, one delivery), never reload;
//   - by-zero  + non-equivalent re-execution (ISR changed an operand): must
//     kill, abort and REALLY reload (LoadEn count == 2) and deliver the new
//     request's own result;
//   - MIN/-1  overflow (signed DIV): same equivalence / mismatch pair.
//
// Oracle: for each scenario the EXPECTED value is obtained by a separate
// plain computation with NO detach (independent reference, not read from
// bg_result_q); the pass/fail checks are the result value, the LoadEn edge
// count (external div_loaden_o port), the delivery (accept) count and the
// episode terminal state (slot cleared).  Unit-harness convention: the ALU
// swaps A/B internally, so drive_div(a,b) computes b/a (divisor = a).
// ===========================================================================
module tb_s1_identity;
  import cv32e40p_pkg::*;
  logic clk = 0; always #5 clk = ~clk;
  logic rst = 0, en = 0, ab = 0, bs = 0, bm = 0, xr = 0, te = 0, accept = 1;
  logic [31:0] a = 0, b = 0, pc = 0, mepc = 0, result;
  logic ready, busy, cmp, loaden, bgact, divin;
  alu_opcode_e op = ALU_ADD;
  logic ex_ready, ex_accept;
  assign ex_ready  = ready & accept;
  assign ex_accept = accept;
  cv32e40p_alu dut (
      .clk(clk), .rst_n(rst), .enable_i(en), .operator_i(op),
      .operand_a_i(a), .operand_b_i(b), .operand_c_i(32'd0),
      .vector_mode_i(2'b00), .bmask_a_i(5'd0), .bmask_b_i(5'd0), .imm_vec_ext_i(2'd0),
      .is_clpx_i(1'b0), .is_subrot_i(1'b0), .clpx_shift_i(2'd0),
      .result_o(result), .comparison_result_o(cmp),
      .ready_o(ready), .ex_ready_i(ex_ready), .ex_accept_i(ex_accept), .trap_enter_i(te),
      .abort_div_i(ab), .div_busy_o(busy),
      .pc_i(pc), .bg_start_i(bs), .bg_mret_i(bm), .bg_xret_i(xr), .mepc_i(mepc),
      .div_in_ex_o(divin), .div_loaden_o(loaden), .bg_active_o(bgact));
  integer errors = 0, scen = 0;
  integer n_loaden = 0, n_accept = 0;
  logic [31:0] rc;
  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask
  task reset_dut;
    begin rst=0; en=0; ab=0; bs=0; bm=0; xr=0; te=0; accept=1; op=ALU_ADD; a=0; b=0; pc=0; mepc=0;
          repeat (2) tick(); rst = 1; tick(); end
  endtask
  task drive; input alu_opcode_e dop; input [31:0] da; input [31:0] db; input [31:0] dpc;
    begin en=1; op=dop; a=da; b=db; pc=dpc; #1; end endtask
  task drive_idle; input [31:0] dpc; begin en=0; op=ALU_ADD; pc=dpc; #1; end endtask
  task detach; begin ab=1; bs=1; #1; tick(); ab=0; bs=0; #1; end endtask
  task mret_to; input [31:0] addr; begin mepc=addr; bm=1; #1; tick(); bm=0; #1; end endtask
  always @(posedge clk) begin
    if (loaden) n_loaden = n_loaden + 1;
    if (ready && ex_accept && divin) n_accept = n_accept + 1;
  end
  task chk; input string nm; input string desc; input cond;
    begin if (cond) $display("  PASS %0s [%0s]", nm, desc);
          else begin $display("  FAIL %0s [%0s]", nm, desc); errors = errors + 1; end
    end endtask
  // plain reference computation with no detach (independent oracle)
  task ref_calc; input alu_opcode_e rop; input [31:0] ra; input [31:0] rb;
    output [31:0] refv;
    integer cyc;
    begin reset_dut(); drive(rop, ra, rb, 32'h100);
          cyc = 0;
          while ((ready !== 1'b1) && (cyc < 150)) tick();
          refv = result; drive_idle(32'h200); repeat (2) tick(); end
  endtask
  // detach -> mret -> re-execute with the same PC and given operands
  task scen_run; input alu_opcode_e rop; input [31:0] ra; input [31:0] rb;
    input [31:0] ra2; input [31:0] rb2; input string label;
    input logic expect_equiv;      // 1: re-execution is equivalent -> consume
    logic [31:0] ref_eq, ref_ne;
    integer cyc;
    begin
      scen = scen + 1;
      ref_calc(rop, ra, rb, ref_eq);                 // reference: original request
      if (expect_equiv) begin
        reset_dut();
        n_loaden = 0; n_accept = 0;
        drive(rop, ra, rb, 32'h100);
        repeat (3) tick();
        detach();
        drive_idle(32'h200);
        cyc = 0;
        while ((dut.bg_valid_q !== 1'b1) && (cyc < 80)) tick();   // wait for capture
        mret_to(32'h100);
        drive(rop, ra, rb, 32'h100);                  // EQUIVALENT re-execution
        n_accept = 0;                                  // count only this segment
        // The consume is decided combinationally on the drive cycle: read the
        // delivered value while bg_result_sel is still active (posedge not
        // yet taken), then tick to commit the consume (kill -> IDLE).
        rc = result;
        tick();
        drive_idle(32'h300); repeat (2) tick();
        chk(label, $sformatf("consumes the retained value (%h == ref %h)", rc, ref_eq),
            rc === ref_eq);
        chk(label, $sformatf("LoadEn == 1 (no reload; got %0d)", n_loaden),
            n_loaden == 1);
        chk(label, $sformatf("deliveries == 1 (got %0d)", n_accept), n_accept == 1);
        $display("    [dbg %0s] state=%0d valid=%0d pc=%08x", label,
                 dut.bg_state_q, dut.bg_valid_q, dut.bg_pc_q);
        chk(label, "slot cleared (IDLE, payload invalid, pc cleared)",
            (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0) &&
            (dut.bg_pc_q === 32'd0));
      end else begin
        ref_calc(rop, ra2, rb2, ref_ne);              // reference: NEW request
        reset_dut();
        n_loaden = 0; n_accept = 0;
        drive(rop, ra, rb, 32'h100);
        repeat (3) tick();
        detach();
        drive_idle(32'h200);
        cyc = 0;
        while ((dut.bg_valid_q !== 1'b1) && (cyc < 80)) tick();
        mret_to(32'h100);
        drive(rop, ra2, rb2, 32'h100);                // NON-EQUIVALENT re-execution
        n_accept = 0;                                  // count only this segment
        chk(label, "mismatch recognized", dut.bg_req_mism === 1'b1);
        cyc = 0;
        while ((ready !== 1'b1) && (cyc < 150)) tick();
        rc = result;
        tick();                                        // FINISH-exit accept
        drive_idle(32'h300); repeat (2) tick();
        chk(label, $sformatf("recomputes with the new operands (%h == ref %h)", rc, ref_ne),
            rc === ref_ne);
        chk(label, $sformatf("LoadEn == 2 (real reload; got %0d)", n_loaden),
            n_loaden == 2);
        chk(label, $sformatf("deliveries == 1 (got %0d)", n_accept), n_accept == 1);
        chk(label, "slot cleared (IDLE, payload invalid)",
            (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
      end
    end
  endtask

  initial begin
    // E11: by-zero equivalent consume.  Unit harness: divisor = operand_a,
    // so DIVU(dividend, 0) is driven as (a=0, b=dividend).
    scen_run(ALU_DIVU, 32'd0, 32'd5, 32'd0, 32'd5, "E11 by-zero equivalent", 1'b1);
    // E12: by-zero non-equivalent (ISR changed the DIVISOR to 2) -> real
    // reload; the new quotient 5/2 = 2 differs from the by-zero 0xffffffff,
    // so the value check itself can tell "recomputed" from "stale reuse".
    scen_run(ALU_DIVU, 32'd0, 32'd5, 32'd2, 32'd5, "E12 by-zero mismatch", 1'b0);
    // E13: MIN/-1 overflow equivalent consume (signed DIV)
    scen_run(ALU_DIV, 32'hffffffff, 32'h80000000, 32'hffffffff, 32'h80000000,
             "E13 MIN/-1 equivalent", 1'b1);
    // E14: MIN/-1 overflow non-equivalent -> real reload
    scen_run(ALU_DIV, 32'hffffffff, 32'h80000000, 32'hfffffffd, 32'h80000000,
             "E14 MIN/-1 mismatch", 1'b0);
    if (errors == 0) begin
      $display("S1_IDENTITY_PASS scenarios=%0d", scen);
      $finish;
    end else begin
      $fatal(1, "S1_IDENTITY_FAIL errors=%0d scenarios=%0d", errors, scen);
    end
  end
  initial begin #600000; $fatal(1, "S1_IDENTITY_TIMEOUT"); end
endmodule
