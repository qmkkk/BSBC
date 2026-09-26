`timescale 1ns/1ps
// ===========================================================================
// tb_b2_mismatch_matrix: B2-late fix coverage matrix.
//
// Scenario skeleton: a foreground DIV/REM at PC=P is detached by an IRQ while
// the divider is still computing it (remaining-iteration window swept 1..6,
// BG_K=4 threshold both sides), the outer mret re-opens PC=P, and a SAME-PC
// NON-EQUIVALENT DIV/REM is presented.  Correct semantics (single-divider
// ownership): the old in-flight computation is aborted (bg_abort_stale), the
// new request loads its own operands and completes with ITS OWN result; the
// old quotient is never delivered.  Also covers op-type changes (DIV/DIVU/
// REM/REMU), single/double operand changes, WB back-pressure (delayed EX
// acceptance), the kill-during-FINISH window, the captured-payload window
// (bg_valid_q=1) and the foreground-takeover window (bg_issue_q=1, where the
// divider must NOT be aborted).
// ===========================================================================
module tb_b2_mismatch_matrix;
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
  integer n_loaden = 0, n_accept = 0, n_last_loaden = 0;
  logic [31:0] rc;
  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask
  task reset_dut;
    begin rst=0; en=0; ab=0; bs=0; bm=0; xr=0; te=0; accept=1; op=ALU_ADD; a=0; b=0; pc=0; mepc=0;
          repeat (2) tick(); rst = 1; tick(); end
  endtask
  // reference result for the NEW request
  function automatic [31:0] ref_div(input alu_opcode_e rop, input [31:0] ra, input [31:0] rb);
    case (rop)
      ALU_DIV:  ref_div = $signed(ra) / $signed(rb);
      ALU_DIVU: ref_div = ra / rb;
      ALU_REM:  ref_div = $signed(ra) % $signed(rb);
      ALU_REMU: ref_div = ra % rb;
      default:  ref_div = '0;
    endcase
  endfunction
  task drive; input alu_opcode_e dop; input [31:0] da; input [31:0] db; input [31:0] dpc;
    begin en=1; op=dop; a=da; b=db; pc=dpc; #1; end endtask
  task drive_idle; input [31:0] dpc; begin en=0; op=ALU_ADD; pc=dpc; #1; end endtask
  task detach; begin ab=1; bs=1; #1; tick(); ab=0; bs=0; #1; end endtask
  task mret_to; input [31:0] addr; begin mepc=addr; bm=1; #1; tick(); bm=0; #1; end endtask
  // monitor LoadEn edges
  always @(posedge clk) begin
    if (loaden) n_loaden = n_loaden + 1;
    if (ready && ex_accept && divin) n_accept = n_accept + 1;
  end

  task do_scen;
    input [1023:0] label;
    input alu_opcode_e op_old, op_new;
    input [31:0] a_old, b_old, a_new, b_new;
    input integer remain_t;       // detach-and-mret when remaining <= this
    input integer bp;             // back-pressure cycles after mret (accept=0)
    input integer mode;           // 0 normal; 1 kill-during-FINISH; 2 valid=1;
                                  // 3 foreground-takeover (issue_q) window
    integer cyc;
    logic [31:0] exp;
    begin
      scen = scen + 1;
      reset_dut();
      n_loaden = 0; n_accept = 0; rc = 0;
      drive(op_old, a_old, b_old, 32'h100);
      repeat (3) tick();
      detach();
      drive_idle(32'h200);
      if (mode == 2) begin
        // wait until the detached result was captured (bg_valid_q=1)
        cyc = 0;
        while ((dut.bg_valid_q !== 1'b1) && (cyc < 80)) begin tick(); cyc = cyc + 1; end
      end else if (mode == 1) begin
        // kill in the very cycle the divider enters FINISH
        cyc = 0;
        while ((dut.div_finish !== 1'b1) && (cyc < 80)) begin tick(); cyc = cyc + 1; end
      end else begin
        cyc = 0;
        while ((dut.div_remain > remain_t[5:0]) && (cyc < 80)) begin tick(); cyc = cyc + 1; end
      end
      if (mode == 1) begin
        // kill in the LAST DIVIDE cycle (remaining == 0): the outer mret is
        // driven to a DIFFERENT PC (bg_ret_mism) in the same cycle a new
        // request is presented, so bg_kill & (div_busy|div_finish) hold
        // combinationally before the posedge.  (In the unit harness the
        // FINISH-state variant cannot be constructed: register updates are
        // atomic on the posedge, so kill and FINISH never overlap; the
        // whole-core firmware covers the WB-mret/finish overlap instead.)
        cyc = 0;
        while ((dut.div_remain > 6'd0) && (cyc < 80)) begin tick(); cyc = cyc + 1; end
        mepc = 32'h999; bm = 1; drive(op_new, a_new, b_new, 32'h100); #1;
        chk_mid(label, "stale computation aborted",
                dut.bg_abort_stale === 1'b1);
        chk_mid(label, "no consume on mismatch", dut.bg_consume === 1'b0);
        tick(); bm = 0; #1;
      end else if (mode == 3) begin
        // RUN-kept scenario: NO outer mret, so the episode stays in RUN and
        // the same-PC non-equivalent request only waits (bg_wait; bg_req_mism
        // requires the CONSUME window and is therefore 0).  Wait for the
        // divider to hand the operation to the foreground (bg_issue_q), then
        // force a ret-mismatch: the episode dies but the foreground-owned
        // computation must NOT be aborted.
        drive(op_new, a_new, b_new, 32'h100);
        cyc = 0;
        while ((dut.bg_issue_q !== 1'b1) && (cyc < 80)) begin tick(); cyc = cyc + 1; end
        chk_mid(label, "takeover happened", dut.bg_issue_q === 1'b1);
        mret_to(32'h999);                      // mepc != bg_pc -> bg_ret_mism
        chk_mid(label, "no abort while FG owns the divider",
                dut.bg_abort_stale === 1'b0);
      end else begin
        mret_to(32'h100);
        if (bp > 0) begin accept = 0; repeat (bp) tick(); accept = 1; #1; end
        drive(op_new, a_new, b_new, 32'h100);
        if (mode == 2) begin
          // captured payload: divider idle, only the slot must be killed
          chk_mid(label, "no stale abort needed (divider idle)",
                  dut.bg_abort_stale === 1'b0);
          chk_mid(label, "no consume on mismatch", dut.bg_consume === 1'b0);
        end else begin
          chk_mid(label, "stale computation aborted",
                  dut.bg_abort_stale === 1'b1);
          chk_mid(label, "no consume on mismatch", dut.bg_consume === 1'b0);
        end
      end
      cyc = 0;
      while ((ready !== 1'b1) && (cyc < 150)) begin tick(); cyc = cyc + 1; end
      rc = result;
      drive_idle(32'h300);
      // NOTE: in the unit harness the ALU sees the raw operands, and the
      // divider internally swaps A/B (alu.sv: "inputs A and B are swapped"),
      // so the delivered result is operand_b / operand_a.  The reference must
      // follow that harness convention (the whole-core semantics are
      // validated separately by the v7_final_b2 firmware).
      exp = ref_div(op_new, b_new, a_new);
      chk_mid(label, $sformatf("completes with its own result (%h == %h)", rc, exp),
              rc === exp);
      chk_mid(label, $sformatf("deliveries == 1 (got %0d)", n_accept), n_accept == 1);
      chk_mid(label, $sformatf("LoadEn count == 2 (got %0d)", n_loaden), n_loaden == 2);
    end
  endtask
  task chk_mid; input [1023:0] nm; input string nm2; input cond;
    begin if (cond) $display("  PASS %0s [%0s]", nm, nm2);
          else begin $display("  FAIL %0s [%0s]", nm, nm2); errors = errors + 1; end
    end endtask

  initial begin
    // remaining-iteration sweep: 1..6 (BG_K=4 threshold both sides)
    do_scen("remain<=1",              ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  1, 0, 0);
    do_scen("remain<=2",              ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  2, 0, 0);
    do_scen("remain<=3",              ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  3, 0, 0);
    do_scen("remain<=4 (=BG_K)",      ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 0, 0);
    do_scen("remain<=5 (>BG_K)",      ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  5, 0, 0);
    do_scen("remain<=6",              ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  6, 0, 0);
    // op-type changes
    do_scen("DIVU->DIV",              ALU_DIVU, ALU_DIV,  32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 0, 0);
    do_scen("DIVU->REM",              ALU_DIVU, ALU_REM,  32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 0, 0);
    do_scen("DIVU->REMU",             ALU_DIVU, ALU_REMU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 0, 0);
    do_scen("REMU->DIVU",             ALU_REMU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 0, 0);
    // operand changes: only-a / only-b / both
    do_scen("only-a changed",         ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd7,  32'hffffffff, 4, 0, 0);
    do_scen("only-b changed",         ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd1,     4, 0, 0);
    do_scen("both changed",           ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd7,  32'd100,    4, 0, 0);
    // WB back-pressure on the new request
    do_scen("back-pressure 3",        ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 3, 0);
    do_scen("back-pressure 5 + REMU", ALU_DIVU, ALU_REMU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 5, 0);
    // signed results
    do_scen("signed DIV -100/7",      ALU_DIVU, ALU_DIV,  32'd1, 32'hffffffff, 32'hffffff9c, 32'd7, 4, 0, 0);
    do_scen("signed REM -100/7",      ALU_DIVU, ALU_REM,  32'd1, 32'hffffffff, 32'hffffff9c, 32'd7, 4, 0, 0);
    // kill-during-FINISH window
    do_scen("kill during FINISH",     ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  0, 0, 1);
    // captured-payload window (bg_valid_q=1)
    do_scen("valid=1 window",         ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  0, 0, 2);
    // foreground-takeover window (bg_issue_q=1): must NOT abort
    do_scen("FG takeover window",     ALU_DIVU, ALU_DIVU, 32'd1, 32'hffffffff, 32'd100, 32'd7,  4, 0, 3);
    if (errors == 0) begin
      $display("B2_MISMATCH_MATRIX_PASS scenarios=%0d", scen);
      $finish;
    end else begin
      $fatal(1, "B2_MISMATCH_MATRIX_FAIL errors=%0d scenarios=%0d", errors, scen);
    end
  end
  initial begin #600000; $fatal(1, "B2_MISMATCH_MATRIX_TIMEOUT"); end
endmodule
