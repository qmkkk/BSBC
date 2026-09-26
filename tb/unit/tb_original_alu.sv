`timescale 1ns/1ps
// ===========================================================================
// tb_original_alu (final-round H1 rewrite): canonical ALU-level scenarios with
// strict auto-failing oracles (no "print and hope" checks).
//
//  1. CONTROL            : plain DIVU(100,7) -> 14 with ready=1
//  2. SAME_PC_BUSY       : ISR's same-PC DIVU(100,7) while the episode RUNs ->
//                          NOT the consumer, really accepted, own result 14
//  3. MISMATCH_MRET      : mret to a non-owner PC -> episode killed
//  4. LATER_SAME_PC_RETURN: after invalidation, a later same-PC request is an
//                          ordinary request (14, no consume)
//  5. BACKPRESSURE       : matched mret -> CONSUME; owner DIV under accept=0:
//                          no consume, slot held, stable retained value; on
//                          acceptance -> consume delivers 0xffffffff and the
//                          slot is released
// Any assertion violation or timeout -> $fatal (non-zero exit).
// ===========================================================================
module tb_original_alu;
  import cv32e40p_pkg::*;
  logic clk = 0; always #5 clk = ~clk;
  logic rst = 0, en = 0, ab = 0, bs = 0, bm = 0, xr = 0, te = 0, allow = 1;
  logic [31:0] a = 0, b = 0, pc = 0, mepc = 0, result;
  logic ready, busy, cmp, loaden, divin, bgact;
  alu_opcode_e op = ALU_ADD;
  logic ex_ready, ex_accept;
  assign ex_ready  = ready & allow;
  assign ex_accept = allow;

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

  integer errors = 0, loads, cyc;
  logic [31:0] rc2, rc4;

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
      rst = 0; en = 0; ab = 0; bs = 0; bm = 0; xr = 0; te = 0; allow = 1;
      op = ALU_ADD; a = 0; b = 0; pc = 0; mepc = 0;
      repeat (2) tick();
      rst = 1;
      tick();
    end
  endtask
  task start_background;
    begin
      en = 1; op = ALU_DIVU; a = 1; b = 32'hffffffff; pc = 32'h100; #1;
      repeat (3) tick();
      ab = 1; bs = 1; #1; tick(); ab = 0; bs = 0; #1;
      en = 0; op = ALU_ADD; pc = 32'h200; #1;
    end
  endtask
  task wait_ready;
    input integer limit;
    begin
      cyc = 0;
      while ((ready !== 1'b1) && (cyc < limit)) begin tick(); cyc = cyc + 1; end
      if (ready !== 1'b1) $fatal(1, "wait_ready timeout");
    end
  endtask

  initial begin
    // ---- 1. CONTROL ----
    reset_dut();
    en = 1; op = ALU_DIVU; a = 7; b = 100; pc = 32'h100; #1;
    wait_ready(80);
    $display("CONTROL normal 100/7 result=%h expected=0000000e ready=%0b", result, ready);
    chk("OAL.1 control completed", ready === 1'b1);
    chk("OAL.2 control result = 14", result === 32'd14);

    // ---- 2. SAME_PC_BUSY ----
    reset_dut();
    start_background();
    en = 1; op = ALU_DIVU; a = 7; b = 100; pc = 32'h100; #1;
    chk("OAL.3 ISR same-PC request is not the consumer", dut.bg_same === 1'b0);
    loads = 0; cyc = 0;
    while ((ready !== 1'b1) && (cyc < 120)) begin
      if (loaden) loads = loads + 1;
      tick(); cyc = cyc + 1;
    end
    if (ready !== 1'b1) $fatal(1, "OAL: SAME_PC_BUSY timeout");
    if (loaden) loads = loads + 1;
    rc2 = result;
    en = 0; op = ALU_ADD; pc = 32'h204; #1; tick(); tick();
    $display("SAME_PC_BUSY result=%h ready=%b loads=%0d bg_same=%0b", rc2, ready, loads, dut.bg_same);
    chk("OAL.4 ISR request completed", ready === 1'b1);
    chk("OAL.5 ISR same-PC result = 14", rc2 === 32'd14);
    chk("OAL.6 ISR request really accepted (LoadEn)", loads >= 1);
    chk("OAL.7 not the consumer throughout (bg_same=0)", dut.bg_same === 1'b0);

    // ---- 3. MISMATCH_MRET ----
    reset_dut();
    start_background();
    repeat (40) tick();
    chk("OAL.8 episode retained before mismatch", (dut.bg_active_q === 1'b1) && (dut.bg_valid_q === 1'b1));
    mepc = 32'h200; bm = 1; #1; tick(); bm = 0; #1;
    $display("MISMATCH_MRET active=%0b valid=%0b after_mret=%0b",
             dut.bg_active_q, dut.bg_valid_q, dut.bg_after_mret_q);
    chk("OAL.9 mismatch mret kills the episode", dut.bg_active_q === 1'b0);
    chk("OAL.10 payload dropped", dut.bg_valid_q === 1'b0);

    // ---- 4. LATER_SAME_PC_RETURN ----
    en = 1; op = ALU_DIVU; a = 7; b = 100; pc = 32'h100; #1;
    cyc = 0; loads = 0;
    while ((ready !== 1'b1) && (cyc < 120)) begin
      if (loaden) loads = loads + 1;
      tick(); cyc = cyc + 1;
    end
    if (ready !== 1'b1) $fatal(1, "OAL: LATER_SAME_PC_RETURN timeout");
    if (loaden) loads = loads + 1;
    rc4 = result;
    en = 0; op = ALU_ADD; pc = 32'h208; #1;
    $display("LATER_SAME_PC_RETURN result=%h ready=%b consume=%0b accepted=%0b",
             rc4, ready, dut.bg_consume, loads);
    chk("OAL.11 later same-PC request computes its own result (14)", rc4 === 32'd14);
    chk("OAL.12 no stale consume", dut.bg_consume === 1'b0);
    chk("OAL.13 request accepted by the divider", loads >= 1);

    // ---- 5. BACKPRESSURE (consume window, acceptance gated) ----
    reset_dut();
    start_background();
    repeat (40) tick();
    mepc = 32'h100; bm = 1; #1; tick(); bm = 0; #1;
    chk("OAL.14 consume window open (CONSUME, depth 1)",
        (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd1));
    allow = 0;
    en = 1; op = ALU_DIVU; a = 1; b = 32'hffffffff; pc = 32'h100; #1;
    chk("OAL.15 consumer armed under backpressure", dut.bg_consume_armed === 1'b1);
    chk("OAL.16 no consume while not accepted", dut.bg_consume === 1'b0);
    chk("OAL.17 slot held under backpressure",
        (dut.bg_state_q === 2'd3) && (dut.bg_valid_q === 1'b1));
    chk("OAL.18 no reload into the divider under backpressure", loaden === 1'b0);
    chk("OAL.19 data path carries the retained value", result === 32'hffffffff);
    allow = 1; #1;
    chk("OAL.20 consume on acceptance", dut.bg_consume === 1'b1);
    chk("OAL.21 retained value delivered on acceptance", result === 32'hffffffff);
    tick();
    en = 0; op = ALU_ADD; pc = 32'h20c; #1;
    chk("OAL.22 slot released after acceptance",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));

    if (errors == 0) $display("ORIGINAL_ALU_PASS");
    else begin $display("ORIGINAL_ALU_FAIL errors=%0d", errors); $fatal(1, "ORIGINAL_ALU oracle failed"); end
    $finish;
  end

  initial begin
    #300000;
    $fatal(1, "ORIGINAL_ALU_TIMEOUT");
  end
endmodule
