`timescale 1ns/1ps
// ===========================================================================
// R12 - BSBC episode unit bench (code-audit evidence, NOT a paper experiment)
// ===========================================================================
// Models the EX handshake as cv32e40p_ex_stage does:
//     ex_ready_i  = alu_ready & accept   (ready travelling left)
//     ex_accept_i = accept               (downstream acceptance; in the pinned
//                                         core == bg_accept_o, which does NOT
//                                         contain alu_ready)
// "The instruction in EX" is modelled by the bench-held en/op/a/b/pc.
//
// Discipline: every input change is followed by #1 before a combinational
// output is sampled (Verilator delta-cycle rule), and a tick() is only used
// when a registered effect is expected.
//
// Episode state encoding: 0 = BG_IDLE, 1 = BG_RUN, 2 = BG_HOLD, 3 = BG_CONSUME
// ===========================================================================
module tb_bsbc_r12;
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
  logic [31:0] rc2;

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

  // ---- EX content modelling ------------------------------------------------
  task drive_div;
    input [31:0] pa;
    input [31:0] pb;
    input [31:0] ppc;
    begin
      en = 1; op = ALU_DIVU; a = pa; b = pb; pc = ppc;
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

  // controller trap action: detach the EX DIV/REM and suppress its writeback
  task detach;
    begin
      ab = 1;
      bs = 1;
      #1;
      tick();
      ab = 0;
      bs = 0;
      #1;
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
    $display("=== T1: detach -> background finish -> retain -> backpressure -> consume");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);  // longest: 0xffffffff / 1
    repeat (3) tick();
    chk("T1.1 divider busy mid flight", busy === 1'b1);
    chk("T1.2 EX identity exported", divin === 1'b1);
    detach();
    chk("T1.3 episode live after detach", bgact === 1'b1);
    chk("T1.4 bg pc latched", dut.bg_pc_q === 32'h100);
    chk("T1.5 state = RUN", dut.bg_state_q === 2'd1);
    drive_nondiv(32'h200);
    chk("T1.6 background continues (busy)", busy === 1'b1);
    chk("T1.7 episode not consumed without mret", dut.bg_state_q === 2'd1);

    wait_flag(80);
    chk("T1.8 result retained after finish", dut.bg_valid_q === 1'b1);
    chk("T1.9 retained payload = ffffffff", dut.bg_result_q === 32'hffffffff);
    chk("T1.10 state = HOLD", dut.bg_state_q === 2'd2);
    // let the ISR run its own DIV so that the divider's live output differs
    // from the retained payload (near the end, so no abandon fires)
    cyc = 0;
    while ((dut.div_remain > 6'd4) && (cyc < 80)) begin
      tick();
      cyc = cyc + 1;
    end
    drive_div(32'd1, 32'd100, 32'h204);
    wait_ready(80);
    chk("T1.11 ISR div completed (ready)", ready === 1'b1);
    chk("T1.12 ISR div result differs from retained", result === 32'd100);
    drive_nondiv(32'h208);
    chk("T1.13 episode still retained", (dut.bg_state_q === 2'd2) && (dut.bg_valid_q === 1'b1));

    mret_to(32'h100);
    chk("T1.14 state = CONSUME after mret to bg_pc", dut.bg_state_q === 2'd3);
    // re-issue the original DIV with the ORIGINAL operands -> the retained
    // value is consumed (B2: equivalence required; a different-operand request
    // would recompute instead)
    drive_div(32'd1, 32'hffffffff, 32'h100); /* B2: consumer must be equivalent to the original request */
    chk("T1.15 armed", dut.bg_consume_armed === 1'b1);
    chk("T1.15b consumer does not reload the divider", loaden === 1'b0);
    // BLOCKER-1: downstream backpressure must not change the delivered data
    accept = 0;
    #1;
    chk("T1.16 backpressure: result stays retained", result === 32'hffffffff);
    repeat (3) tick();
    chk("T1.17 backpressure: slot not released", (dut.bg_state_q === 2'd3) && (dut.bg_valid_q === 1'b1));
    chk("T1.18 backpressure: no consume pulse", dut.bg_consume === 1'b0);
    accept = 1;
    #1;
    chk("T1.19 consume delivers retained result", (result === 32'hffffffff) && (dut.bg_consume === 1'b1));
    tick();
    drive_nondiv(32'h20c);  // the instruction retired -> EX refilled
    chk("T1.20 slot released on real acceptance", dut.bg_state_q === 2'd0);
    chk("T1.21 payload invalidated", dut.bg_valid_q === 1'b0);
    chk("T1.22 divider idle after consume", busy === 1'b0);

    // -----------------------------------------------------------------------
    $display("=== T2: same-PC new request inside the ISR must be recomputed");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    chk("T2.0 background running", busy === 1'b1);
    drive_div(32'd1, 32'd100, 32'h100);  // same PC, no mret yet
    chk("T2.1 not treated as consumer", dut.bg_consume_armed === 1'b0);
    chk("T2.2 waiting on the divider", dut.bg_wait === 1'b1);
    chk("T2.3 detached work abandoned", dut.bg_abandon_now === 1'b1);
    tick();
    chk("T2.4 episode torn down by abandon", dut.bg_state_q === 2'd0);
    wait_ready(80);
    chk("T2.5 new same-PC request computed = 100", result === 32'd100);
    drive_nondiv(32'h204);

    // -----------------------------------------------------------------------
    $display("=== T3: inner exception depth keeps the slot; outer mret consumes");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    chk("T3.1 retained", dut.bg_valid_q === 1'b1);
    te = 1; #1; tick(); te = 0; #1;
    chk("T3.2 depth = 2 after inner trap", dut.bg_ntrap_q === 2'd2);
    mret_to(32'h300);
    chk("T3.3 inner mret keeps slot", (dut.bg_valid_q === 1'b1) && (dut.bg_ntrap_q === 2'd1));
    chk("T3.4 inner mret does not open consume window", dut.bg_state_q === 2'd2);
    mret_to(32'h100);
    chk("T3.5 outer mret opens consume window", dut.bg_state_q === 2'd3);
    drive_div(32'd1, 32'hffffffff, 32'h100); /* B2: equivalent consumer */
    chk("T3.6 consume delivers retained", result === 32'hffffffff);
    tick();
    drive_nondiv(32'h304);
    chk("T3.7 episode closed", dut.bg_state_q === 2'd0);

    // -----------------------------------------------------------------------
    $display("=== T4: mismatching mret invalidates slot AND aborts stale work");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    chk("T4.1 background running", busy === 1'b1);
    mret_to(32'h999);
    chk("T4.2 episode invalidated", dut.bg_state_q === 2'd0);
    chk("T4.3 payload dropped", dut.bg_valid_q === 1'b0);
    tick();
    chk("T4.4 stale divider work aborted", busy === 1'b0);
    chk("T4.5 divider ready again", ready === 1'b1);
    drive_div(32'd1, 32'd42, 32'h500);
    wait_ready(80);
    chk("T4.6 fresh division correct", result === 32'd42);
    drive_nondiv(32'h504);

    // -----------------------------------------------------------------------
    $display("=== T5: a second bg_start while live must not clobber the episode");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    pc = 32'h700; bs = 1; #1; tick(); bs = 0; #1;
    chk("T5.1 owner PC unchanged", dut.bg_pc_q === 32'h100);
    chk("T5.2 payload kept", (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));
    mret_to(32'h100);
    drive_div(32'd1, 32'hffffffff, 32'h100); /* B2: equivalent consumer */
    chk("T5.3 consume still correct", result === 32'hffffffff);
    tick();
    drive_nondiv(32'h204);

    // -----------------------------------------------------------------------
    $display("=== T6: nesting overflow is fail-safe (no silent saturation)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    te = 1; #1; tick(); te = 0; #1;   // depth 2
    te = 1; #1; tick(); te = 0; #1;   // depth 3 (= max)
    chk("T6.1 depth at max", dut.bg_ntrap_q === 2'd3);
    te = 1; #1; tick(); te = 0; #1;   // overflow condition is SAMPLED here
    // P0-1: the tear-down is driven from the registered condition, so the
    // episode is still live in this cycle; it must not consume or commit.
    chk("T6.1b overflow pending, episode still live", (dut.bg_overflow_q === 1'b1) && (dut.bg_state_q === 2'd1));
    chk("T6.1c no payload captured by the overflow cycle", dut.bg_valid_q === 1'b0);
    tick();                            // registered tear-down takes effect
    chk("T6.2 overflow tears episode down", dut.bg_state_q === 2'd0);
    chk("T6.3 payload dropped", dut.bg_valid_q === 1'b0);
    chk("T6.3b owner PC cleared", dut.bg_pc_q === 32'b0);
    chk("T6.4 stale work aborted", busy === 1'b0);

    // -----------------------------------------------------------------------
    $display("=== T7: dret/uret fail-safe invalidation");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    xr = 1; #1; tick(); xr = 0; #1;
    chk("T7.1 dret tears episode down", dut.bg_state_q === 2'd0);
    tick();
    chk("T7.2 stale work aborted", busy === 1'b0);

    // -----------------------------------------------------------------------
    $display("=== T8: detach in the LoadEn window (op accepted this cycle)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    chk("T8.1 divider accepted the op", loaden === 1'b1);
    chk("T8.2 no DIVIDE yet (busy=0)", busy === 1'b0);
    chk("T8.3 EX identity exported", divin === 1'b1);
    detach();
    drive_nondiv(32'h200);
    chk("T8.4 episode live", bgact === 1'b1);
    chk("T8.5 divider continues in background", busy === 1'b1);
    wait_flag(80);
    chk("T8.6 result retained", dut.bg_result_q === 32'hffffffff);
    mret_to(32'h100);
    drive_div(32'd1, 32'hffffffff, 32'h100); /* B2: equivalent consumer */
    chk("T8.7 consume delivers retained value", result === 32'hffffffff);
    tick();
    drive_nondiv(32'h204);

    // -----------------------------------------------------------------------
    $display("=== T9: FINISH cycle exports no detach-eligible fact");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    cyc = 0;
    while ((dut.div_finish !== 1'b1) && (cyc < 80)) begin
      tick();
      cyc = cyc + 1;
    end
    chk("T9.1 reached FINISH", dut.div_finish === 1'b1);
    chk("T9.2 busy=0 in FINISH", busy === 1'b0);
    chk("T9.3 no accept in FINISH", loaden === 1'b0);
    chk("T9.4 controller detach term would be 0", ((divin & (busy | loaden)) === 1'b0));
    drive_nondiv(32'h200);

    // -----------------------------------------------------------------------
    $display("=== T10: consume-window redirect kills the episode (P1-1)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    chk("T10.1 episode running, divider busy", (dut.bg_state_q === 2'd1) && (busy === 1'b1));
    mret_to(32'h100);               // trap returned to the owner PC -> CONSUME
    chk("T10.2 consume window open while divider still owns the work",
        (dut.bg_state_q === 2'd3) && (dut.bg_valid_q === 1'b0));
    te = 1; #1; tick(); te = 0; #1; // new trap taken inside the consume window
    chk("T10.3 depth = 2 after the new trap", dut.bg_ntrap_q === 2'd2);
    chk("T10.4 consume window still open",
        (dut.bg_state_q === 2'd3) && (dut.bg_valid_q === 1'b0));
    mret_to(32'h300);               // redirecting return (mepc != bg_pc)
    chk("T10.5 redirect return kills the episode", dut.bg_state_q === 2'd0);
    chk("T10.6 payload dropped", dut.bg_valid_q === 1'b0);
    chk("T10.7 owner PC cleared", dut.bg_pc_q === 32'b0);
    chk("T10.8 stale divider work aborted", busy === 1'b0);
    chk("T10.9 divider ready again", ready === 1'b1);
    drive_div(32'd1, 32'd42, 32'h100);  // later execution of the SAME pc
    wait_ready(80);
    chk("T10.10 same-PC later request computes its own result (42)", result === 32'd42);
    drive_nondiv(32'h304);

    // -----------------------------------------------------------------------
    $display("=== T11: legitimate consecutive trap in the consume window survives");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    mret_to(32'h100);
    chk("T11.1 consume window open", dut.bg_state_q === 2'd3);
    te = 1; #1; tick(); te = 0; #1;  // new trap, handler keeps mepc = owner PC
    chk("T11.2 depth = 2", dut.bg_ntrap_q === 2'd2);
    mret_to(32'h100);                // return to the owner PC (not a redirect)
    chk("T11.3 episode survives and stays in the consume window",
        (dut.bg_state_q === 2'd3) && (dut.bg_valid_q === 1'b1) && (dut.bg_ntrap_q === 2'd1));
    drive_div(32'd1, 32'hffffffff, 32'h100); /* B2: equivalent consumer */
    chk("T11.4 consumer armed", dut.bg_consume_armed === 1'b1);
    chk("T11.5 retained result delivered", result === 32'hffffffff);
    tick();
    drive_nondiv(32'h204);
    chk("T11.6 episode closed by consume", dut.bg_state_q === 2'd0);

    // -----------------------------------------------------------------------
    $display("=== T12: reset during an episode clears the whole episode state");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    chk("T12.1 episode live before reset", bgact === 1'b1);
    rst = 0; tick(); tick(); rst = 1; tick();
    chk("T12.2 state idle", dut.bg_state_q === 2'd0);
    chk("T12.3 payload invalid", (dut.bg_valid_q === 1'b0) && (dut.bg_result_q === 32'b0));
    chk("T12.4 owner pc cleared", dut.bg_pc_q === 32'b0);
    chk("T12.5 depth cleared", dut.bg_ntrap_q === 2'd0);
    chk("T12.6 issue flag cleared", dut.bg_issue_q === 1'b0);
    chk("T12.7 overflow latch cleared", dut.bg_overflow_q === 1'b0);

    // -----------------------------------------------------------------------
    // T13: mandatory same-cycle combinations on the episode boundary
    // -----------------------------------------------------------------------
    $display("=== T13.1 detach in the last DIVIDE cycle (start + divider FINISH)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    tick();                             // LoadEn edge: counter loaded, DIVIDE entered
    cyc = 0;
    while ((dut.alu_div_i.Cnt_DP !== 6'd0) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    chk("T13.1.0 last DIVIDE cycle reached",
        (dut.alu_div_i.Cnt_DP === 6'd0) && (dut.alu_div_i.State_SP === 2'd1));
    detach();
    chk("T13.1.1 episode started", (dut.bg_state_q === 2'd1) && (dut.bg_valid_q === 1'b0));
    chk("T13.1.2 divider reached FINISH", dut.div_finish === 1'b1);
    drive_nondiv(32'h200);
    tick();
    chk("T13.1.3 result captured after the boundary",
        (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));
    chk("T13.1.4 state = HOLD", dut.bg_state_q === 2'd2);

    $display("=== T13.2 mret + divider FINISH in the same cycle (capture inside CONSUME)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();                  // let the detached work advance
    detach();
    drive_nondiv(32'h200);
    cyc = 0;
    while ((dut.alu_div_i.Cnt_DP !== 6'd0) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    mepc = 32'h100; bm = 1; #1;
    chk("T13.2.1 mret issued in the last DIVIDE cycle", dut.bg_ret_match === 1'b1);
    tick(); bm = 0; drive_nondiv(32'h200); #1;
    chk("T13.2.2 state = CONSUME at the finish edge", dut.bg_state_q === 2'd3);
    tick();
    chk("T13.2.3 payload captured while in CONSUME",
        (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));
    drive_div(32'd1, 32'hffffffff, 32'h100); /* B2: equivalent consumer */
    chk("T13.2.4 consumer delivered the retained value", result === 32'hffffffff);
    tick();
    drive_nondiv(32'h204);
    chk("T13.2.5 episode closed", dut.bg_state_q === 2'd0);

    $display("=== T13.3 mismatch mret while the divider holds FINISH (kill + abort)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    accept = 0;                         // keep the divider in FINISH
    cyc = 0;
    while ((dut.div_finish !== 1'b1) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    tick();                             // capture edge
    chk("T13.3.1 FINISH reached and payload valid",
        (dut.div_finish === 1'b1) && (dut.bg_valid_q === 1'b1));
    mepc = 32'h999; bm = 1; #1;
    chk("T13.3.2 kill in the FINISH cycle", dut.bg_kill === 1'b1);
    tick(); bm = 0; accept = 1; #1;
    chk("T13.3.3 episode gone", (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    chk("T13.3.4 payload cleared", dut.bg_result_q === 32'b0);
    chk("T13.3.5 stale divider work aborted", (busy === 1'b0) && (ready === 1'b1));
    drive_div(32'd1, 32'd42, 32'h500);
    wait_ready(80);
    chk("T13.3.6 fresh division correct", result === 32'd42);
    drive_nondiv(32'h504);

    $display("=== T13.4 divider FINISH + new foreground DIV (forced drain)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    accept = 0;                         // no downstream acceptance yet
    cyc = 0;
    while ((dut.div_finish !== 1'b1) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    drive_div(32'd1, 32'd42, 32'h300);  // different PC -> foreground request
    #1;
    chk("T13.4.1 episode stalls the new request",
        (dut.bg_wait === 1'b1) && (dut.bg_stall === 1'b1));
    chk("T13.4.2 forced drain of the FINISH state", dut.bg_rdy_force === 1'b1);
    tick();
    chk("T13.4.3 divider released to IDLE", (dut.div_finish === 1'b0) && (busy === 1'b0));
    chk("T13.4.4 new request accepted", dut.div_loaden === 1'b1);
    tick();
    accept = 1;
    cyc = 0;
    while ((dut.div_finish !== 1'b1) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    chk("T13.4.5 foreground division completed with its own result", result === 32'd42);
    drive_nondiv(32'h304);

    $display("=== T13.5 inner trap while the divider holds FINISH");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    accept = 0;
    cyc = 0;
    while ((dut.div_finish !== 1'b1) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    tick();                             // capture edge -> HOLD
    te = 1; #1;
    chk("T13.5.1 trap and FINISH in the same cycle",
        (dut.div_finish === 1'b1) && (dut.bg_active_q === 1'b1));
    tick(); te = 0; #1;
    chk("T13.5.2 depth = 2", dut.bg_ntrap_q === 2'd2);
    chk("T13.5.3 payload preserved", (dut.bg_valid_q === 1'b1) && (dut.bg_result_q === 32'hffffffff));
    chk("T13.5.4 state unchanged (HOLD) and no kill",
        (dut.bg_state_q === 2'd2) && (dut.bg_kill === 1'b0));
    accept = 1;
    tick();

    // -----------------------------------------------------------------------
    $display("=== T14: non-equivalent same-PC request invalidates and recomputes (B2)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    wait_flag(80);
    mret_to(32'h100);                       // CONSUME, depth 1
    chk("T14.0 consume window open (base depth)",
        (dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd1));
    drive_div(32'd7, 32'd100, 32'h100);     // SAME PC, DIFFERENT operands
    chk("T14.1 request-mismatch detected", dut.bg_req_mism === 1'b1);
    chk("T14.2 not the consumer (bg_same=0)", dut.bg_same === 1'b0);
    chk("T14.3 stale payload not selected", dut.bg_result_sel === 1'b0);
    chk("T14.4 request accepted by the divider (LoadEn)", loaden === 1'b1);
    wait_ready(120);
    rc2 = result;
    drive_nondiv(32'h300);
    chk("T14.5 mismatch request computes its own 100/7 = 14", rc2 === 32'd14);
    chk("T14.6 episode invalidated (no stale reuse later)",
        (dut.bg_state_q === 2'd0) && (dut.bg_valid_q === 1'b0));
    drive_div(32'd1, 32'hffffffff, 32'h100);  // later EQUIVALENT request
    cyc = 0;
    while ((busy !== 1'b1) && (cyc < 10)) begin tick(); cyc = cyc + 1; end  // accepted
    wait_ready(120);
    rc2 = result;
    drive_nondiv(32'h304);
    chk("T14.7 later equivalent request recomputes 0xffffffff", rc2 === 32'hffffffff);

    // -----------------------------------------------------------------------
    if (errors == 0) $display("R12_UNIT_PASS");
    else $display("R12_UNIT_FAIL errors=%0d", errors);
    $finish;
  end

  initial begin
    #2000000;
    $display("R12_UNIT_TIMEOUT");
    $finish;
  end
endmodule
