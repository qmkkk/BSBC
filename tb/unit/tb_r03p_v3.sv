`timescale 1ns/1ps
// ===========================================================================
// tb_r03p_v3 (final-round H1 rewrite): R03 "same-PC request inside the ISR"
// scenario with a strict, auto-failing oracle.
//
// Scenario: the foreground DIVU(0xffffffff,1) at PC=0x100 is detached (episode
// RUN); the ISR then issues a NEW DIVU(100,7) at the SAME PC.  The new request
// must NOT be the consumer (bg_same=0), it must be really accepted by the
// divider (LoadEn), it must complete with its own result 14, and the detached
// episode must be torn down (abandon) with no stale payload delivered.
// Unique commit: the request is LoadEn-accepted exactly once and no re-accept
// occurs after the stimulus is withdrawn at the completion cycle.
//
// Oracle discipline: every assertion is a hard check and any bounded-wait
// timeout or a second LoadEn triggers $fatal (non-zero exit).  The old oracle
// (result==0 with ready==0) is deliberately removed.
// ===========================================================================
module tb_r03p_v3;
  import cv32e40p_pkg::*;
  logic clk = 0; always #5 clk = ~clk;
  logic rst = 0, en = 0, ab = 0, bs = 0, bm = 0, xr = 0, te = 0, allow = 1;
  logic [31:0] a = 0, b = 0, pc = 0, mepc = 0, result;
  logic ready, busy, cmp, loaden, bgact, divin;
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

  integer errors = 0;
  integer i, loads, cyc;
  logic [31:0] result_cap;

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

  initial begin
    reset_dut();

    // ---- detach the foreground DIVU(0xffffffff,1) at PC=0x100 ----
    en = 1; op = ALU_DIVU; a = 1; b = 32'hffffffff; pc = 32'h100; #1;
    repeat (3) tick();
    chk("R03P.0 foreground DIV mid-flight", busy === 1'b1);
    ab = 1; bs = 1; #1; tick(); ab = 0; bs = 0; #1;
    chk("R03P.1 episode started (RUN)", (bgact === 1'b1) && (dut.bg_state_q === 2'd1));

    // ---- ISR issues the SAME-PC DIVU(100,7) ----
    en = 1; op = ALU_DIVU; a = 7; b = 100; pc = 32'h100; #1;
    chk("R03P.2 not the consumer (bg_same=0)", dut.bg_same === 1'b0);
    chk("R03P.3 waiting on the divider (bg_wait=1)", dut.bg_wait === 1'b1);

    loads = 0; cyc = 0;
    while ((ready !== 1'b1) && (cyc < 120)) begin
      if (loaden) loads = loads + 1;
      tick();
      cyc = cyc + 1;
    end
    if (ready !== 1'b1) $fatal(1, "R03P: ISR request never completed (timeout)");
    if (loaden) loads = loads + 1;              // LoadEn may coincide with the ready cycle
    result_cap = result;                        // sample at the completion cycle
    // withdraw the stimulus at the completion cycle: no re-accept must follow
    en = 0; op = ALU_ADD; pc = 32'h204;
    #1;
    tick(); tick();
    if (loaden) $fatal(1, "R03P: second LoadEn after the request completed");

    $display("R03P final result=%h ready=%b loads=%0d", result_cap, ready, loads);
    chk("R03P.4 ISR request really accepted by the divider (LoadEn)", loads >= 1);
    chk("R03P.5 ISR request completed (ready=1)", ready === 1'b1);
    chk("R03P.6 ISR result = its own 100/7 = 14", result_cap === 32'd14);
    chk("R03P.7 exactly one acceptance (no re-accept)", loads === 1);
    chk("R03P.8 detached episode torn down (state IDLE, no payload)",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    chk("R03P.9 no stale payload ever delivered (bg_result_sel=0)", dut.bg_result_sel === 1'b0);

    if (errors == 0) $display("R03P_V3_PASS");
    else begin $display("R03P_V3_FAIL errors=%0d", errors); $fatal(1, "R03P_V3 oracle failed"); end
    $finish;
  end

  initial begin
    #200000;
    $fatal(1, "R03P_V3_TIMEOUT");
  end
endmodule
