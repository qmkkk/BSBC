`timescale 1ns/1ps
// ===========================================================================
// tb_m1_consume_overflow (M1): BG_CONSUME at depth 2 and 3, overflow window,
// xRET and redirect interactions.
//
// The external review (M1) showed the old S10 argument ("BG_CONSUME can only
// have depth 1") was wrong: the RTL allows consecutive traps up to depth 3 in
// the consume window.  This bench pins the required semantics:
//   A. depth=2 in CONSUME: a same-PC DIV is a NEW request (bg_same=0, no
//      stale payload, own result), the retained payload stays valid.
//   B. depth=3 in CONSUME: same behaviour.
//   C. one more trap at depth=3 sets bg_overflow_q; during the one-cycle
//      window (state still CONSUME, depth=3) a same-PC DIV must not consume
//      nor select the payload; the next cycle kills the episode and clears
//      state/valid/pc/payload/issue.
//   D. after the overflow kill, a same-PC DIV computes its own result.
//   E. dret/uret (bg_xret) in CONSUME+depth=2 kills fail-safe; a later
//      same-PC DIV computes its own result.
//   F. a redirecting mret (mepc != owner PC) in CONSUME+depth=2 kills
//      fail-safe (P1-1 at depth 2).
// Any violation or timeout -> $fatal.
// ===========================================================================
module tb_m1_consume_overflow;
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
      .div_in_ex_o(divin), .div_loaden_o(loaden), .bg_active_o(bgact)
  );

  integer errors = 0, cyc;
  logic [31:0] rc;

  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask
  task chk;
    input [1023:0] nm;
    input         cond;
    begin
      if (cond) $display("  PASS %0s", nm);
      else begin
        $display("  FAIL %0s", nm);
        errors = errors + 1;
      end
    end
  endtask
  task reset_dut;
    begin
      rst = 0; en = 0; ab = 0; bs = 0; bm = 0; xr = 0; te = 0; accept = 1;
      op = ALU_ADD; a = 0; b = 0; pc = 0; mepc = 0;
      repeat (2) tick();
      rst = 1;
      tick();
    end
  endtask
  task drive_div;
    input [31:0] divsr;
    input [31:0] dvnd;
    input [31:0] ppc;
    begin
      en = 1; op = ALU_DIVU; a = divsr; b = dvnd; pc = ppc;
      #1;
    end
  endtask
  task drive_nondiv;
    input [31:0] ppc;
    begin
      en = 0; op = ALU_ADD; pc = ppc;
      #1;
    end
  endtask
  task detach;
    begin
      ab = 1; bs = 1; #1; tick(); ab = 0; bs = 0; #1;
    end
  endtask
  task mret_to;
    input [31:0] addr;
    begin
      mepc = addr; bm = 1; #1; tick(); bm = 0; #1;
    end
  endtask
  task trap;
    begin
      te = 1; #1; tick(); te = 0; #1;
    end
  endtask
  task wait_flag;
    input integer limit;
    begin
      cyc = 0;
      while ((dut.bg_valid_q !== 1'b1) && (cyc < limit)) begin tick(); cyc = cyc + 1; end
    end
  endtask
  // drive a same-PC request and wait for its own completion; returns the value
  task samepc_req;
    input [31:0] divsr;
    input [31:0] dvnd;
    output [31:0] rv;
    begin
      drive_div(divsr, dvnd, 32'h100);
      cyc = 0;
      while ((ready !== 1'b1) && (cyc < 120)) begin tick(); cyc = cyc + 1; end
      if (ready !== 1'b1) $fatal(1, "M1: same-PC request timeout");
      rv = result;
      drive_nondiv(32'h300);
      #1;
    end
  endtask

  initial begin
    // -----------------------------------------------------------------
    $display("=== M1.A/B: CONSUME at depth 2 and 3, same-PC request is a new request");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    mret_to(32'h100);
    chk("M1.A0 CONSUME depth=1", (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd1));
    trap();                                   // depth 2
    chk("M1.A1 depth=2", dut.bg_ntrap_q === 2'd2);
    drive_div(32'd7, 32'd100, 32'h100);
    chk("M1.A2 not the owner (bg_same=0)", dut.bg_same === 1'b0);
    chk("M1.A3 payload not selected", dut.bg_result_sel === 1'b0);
    chk("M1.A4 no consume armed", dut.bg_consume_armed === 1'b0);
    cyc = 0;
    while ((ready !== 1'b1) && (cyc < 120)) begin tick(); cyc = cyc + 1; end
    if (ready !== 1'b1) $fatal(1, "M1.A timeout");
    rc = result;
    drive_nondiv(32'h300); #1;
    chk("M1.A5 same-PC request computes its own 14", rc === 32'd14);
    chk("M1.A6 retained payload untouched",
        (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));

    trap();                                   // depth 3
    chk("M1.B1 depth=3", dut.bg_ntrap_q === 2'd3);
    samepc_req(32'd7, 32'd100, rc);
    chk("M1.B2 same-PC request at depth 3 computes its own 14", rc === 32'd14);
    chk("M1.B3 payload untouched at depth 3",
        (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));

    // -----------------------------------------------------------------
    $display("=== M1.C/D: overflow window at depth 3 must not consume/write back");
    trap();                                   // overflow condition sampled
    chk("M1.C1 overflow pending, episode still in CONSUME",
        (dut.bg_overflow_q === 1'b1) && (dut.bg_state_q === 2'd3));
    drive_div(32'd7, 32'd100, 32'h100);
    chk("M1.C2 no stale consume in the overflow window", dut.bg_consume === 1'b0);
    chk("M1.C3 no stale data selected in the overflow window",
        dut.bg_result_sel === 1'b0);
    tick();                                   // registered teardown
    drive_nondiv(32'h304); #1;
    chk("M1.C4 overflow tears the episode down",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    chk("M1.C5 state fully cleared (pc/payload/issue)",
        (dut.bg_pc_q === 32'b0) && (dut.bg_result_q === 32'b0) &&
        (dut.bg_issue_q === 1'b0) && (dut.bg_ntrap_q === 2'd0));
    samepc_req(32'd7, 32'd100, rc);
    chk("M1.D1 after the overflow kill a same-PC DIV computes its own 14", rc === 32'd14);

    // -----------------------------------------------------------------
    $display("=== M1.E: dret/uret in CONSUME+depth=2 kills fail-safe");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    mret_to(32'h100);
    trap();
    chk("M1.E0 depth=2 in CONSUME", (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd2));
    xr = 1; #1; tick(); xr = 0; #1;
    chk("M1.E1 dret/uret kills the episode",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    samepc_req(32'd7, 32'd100, rc);
    chk("M1.E2 after the xRET kill a same-PC DIV computes its own 14", rc === 32'd14);

    // -----------------------------------------------------------------
    $display("=== M1.F: redirecting mret in CONSUME+depth=2 kills fail-safe (P1-1 at depth 2)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    mret_to(32'h100);
    trap();
    chk("M1.F0 depth=2 in CONSUME", (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd2));
    mret_to(32'h500);
    chk("M1.F1 redirect at depth 2 kills the episode",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    samepc_req(32'd7, 32'd100, rc);
    chk("M1.F2 after the redirect kill a same-PC DIV computes its own 14", rc === 32'd14);

    // -----------------------------------------------------------------
    $display("=== M1.G: trap and consume in the SAME cycle (consume wins, no depth residue)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    mret_to(32'h100);
    drive_div(32'd1, 32'hffffffff, 32'h100);
    te = 1; #1;
    chk("M1.G0 consumer armed in the trap cycle", dut.bg_consume_armed === 1'b1);
    chk("M1.G1 consume fires while the trap enters the same cycle",
        dut.bg_consume === 1'b1);
    chk("M1.G2 kill is asserted (consume dominates the depth update)",
        dut.bg_kill === 1'b1);
    tick(); te = 0; #1;
    chk("M1.G3 episode closed after same-cycle trap+consume", dut.bg_state_q === 2'd0);
    chk("M1.G4 no stale depth residue", dut.bg_ntrap_q === 2'd0);

    // -----------------------------------------------------------------
    if (errors == 0) $display("M1_CONSUME_OVERFLOW_PASS");
    else begin $display("M1_CONSUME_OVERFLOW_FAIL errors=%0d", errors); $fatal(1, "M1 oracle failed"); end
    $finish;
  end

  initial begin
    #500000;
    $fatal(1, "M1_CONSUME_OVERFLOW_TIMEOUT");
  end
endmodule
