`timescale 1ns/1ps
// ===========================================================================
// B1 repro bench: same-PC ISR DIV after a re-trap must NOT consume the old
// retained result (external review counterexample, appendix B1).
//
// Sequence (ALU level, deterministic):
//   (1) foreground DIVU(0xffffffff, 1) at PC=P is detached by IRQ1; the divider
//       finishes in the background and the payload 0xffffffff is retained.
//   (2) the outer mret returns to P -> BG_CONSUME (depth stays 1).
//   (3) IRQ2 is taken BEFORE the original DIV re-enters EX -> depth becomes 2.
//   (4) the second ISR issues a NEW DIVU(100, 7) at the SAME static PC P.
//       The buggy RTL treats it as the original consumer: bg_result_sel picks
//       the stale payload, InVld is suppressed (no divider LoadEn), and the
//       slot is released on acceptance.  Correct behaviour: the new ISR
//       request is an ordinary request (own result 14); the retained payload
//       stays valid until the ORIGINAL DIV re-executes after the ISR returns.
//
// Every check is a hard assertion (errors counter + final FAIL exit).
// ===========================================================================
module tb_alias_after_retrap;
  import cv32e40p_pkg::*;

  logic clk = 0;
  always #5 clk = ~clk;

  logic rst = 0, en = 0, ab = 0, bs = 0, bm = 0, xr = 0, te = 0, accept = 1;
  logic [31:0] a = 0, b = 0, pc = 0, mepc = 0, result;
  logic ready, cmp, busy, loaden, bgact, divin;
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

  integer errors = 0;
  integer cyc;

  task tick;
    begin
      @(posedge clk);
      #1;
      @(negedge clk);
      #1;
    end
  endtask

  task chk;
    input [1023:0] nm;
    input         cond;
    begin
      if (cond) $display("  PASS  %0s", nm);
      else begin
        $display("  FAIL  %0s", nm);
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

  // drive_div(divisor, dividend, pc): the ALU computes operand_b / operand_a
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

  task wait_flag;
    input integer limit;
    begin
      cyc = 0;
      while ((dut.bg_valid_q !== 1'b1) && (cyc < limit)) begin
        tick();
        cyc = cyc + 1;
      end
    end
  endtask

  task wait_ready;
    input integer limit;
    begin
      cyc = 0;
      while ((ready !== 1'b1) && (cyc < limit)) begin
        tick();
        cyc = cyc + 1;
      end
    end
  endtask

  // -------------------------------------------------------------------------
  initial begin
    $display("=== B1: same-PC ISR DIV after a re-trap must not consume the retained payload");

    reset_dut();

    // (1) foreground DIVU(0xffffffff, 1) at PC=P, detached mid-flight
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    chk("B1.0 foreground DIV in flight", busy === 1'b1);
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    chk("B1.1 payload retained = 0xffffffff",
        (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));
    chk("B1.2 state HOLD", dut.bg_state_q === 2'd2);

    // (2) outer mret to P -> CONSUME (depth stays 1)
    mret_to(32'h100);
    chk("B1.3 consume window open (depth=1)",
        (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd1));

    // (3) IRQ2 taken BEFORE the original DIV re-enters EX -> depth=2
    te = 1; #1; tick(); te = 0; #1;
    chk("B1.4 depth = 2 after the re-trap", dut.bg_ntrap_q === 2'd2);
    chk("B1.5 episode still in the consume window", dut.bg_state_q === 2'd3);

    // (4) the second ISR issues a NEW DIVU(100,7) at the SAME static PC
    drive_div(32'd7, 32'd100, 32'h100);
    #1;
    // --- hard assertions of the required semantics (fail on the buggy RTL) ---
    chk("B1.6 same-PC request is NOT the original owner (bg_same=0)",
        dut.bg_same === 1'b0);
    chk("B1.7 stale payload NOT selected (bg_result_sel=0)",
        dut.bg_result_sel === 1'b0);
    chk("B1.8 consume NOT armed for the ISR request",
        dut.bg_consume_armed === 1'b0);
    chk("B1.9 no consume pulse on acceptance",
        dut.bg_consume === 1'b0);
    chk("B1.10 new request accepted by the divider (LoadEn)",
        loaden === 1'b1);
    chk("B1.11 no ready stale result at the LoadEn cycle (ready=0)",
        ready === 1'b0);
    // let the ISR request run to completion: must be its own 100/7 = 14
    wait_ready(80);
    chk("B1.12 ISR request completes", ready === 1'b1);
    chk("B1.13 ISR request result = 14 (its own computation)",
        result === 32'd14);
    chk("B1.14 retained payload untouched by the ISR request",
        (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));
    chk("B1.15 slot still owned by the original episode",
        (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd2));

    // (5) the ISR returns to P (inner mret): depth 2 -> 1
    mret_to(32'h100);
    chk("B1.16 depth back to 1", dut.bg_ntrap_q === 2'd1);

    // (6) the ORIGINAL DIV at P re-executes -> consumes the retained payload
    drive_div(32'd1, 32'hffffffff, 32'h100);
    #1;
    chk("B1.17 original re-execution is the consumer (armed)",
        dut.bg_consume_armed === 1'b1);
    chk("B1.18 retained value delivered on acceptance",
        (result === 32'hffffffff) && (dut.bg_consume === 1'b1));
    tick();
    drive_nondiv(32'h204);
    chk("B1.19 slot released after the original consume",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    chk("B1.20 each request consumed at most once (payload gone, divider idle)",
        (busy === 1'b0) && (dut.bg_result_q === 32'b0));

    // -----------------------------------------------------------------------
    if (errors == 0) $display("ALIAS_AFTER_RETRAP_PASS");
    else $display("ALIAS_AFTER_RETRAP_FAIL errors=%0d", errors);
    $finish;
  end

  initial begin
    #2000000;
    $display("ALIAS_AFTER_RETRAP_TIMEOUT");
    $finish;
  end
endmodule
