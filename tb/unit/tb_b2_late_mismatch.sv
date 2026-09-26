`timescale 1ns/1ps
// ===========================================================================
// tb_b2_probe: B2 differential probe (usable on both pre-fix and post-fix RTL;
// only public episode signals are referenced).
//
// Sequence: foreground DIVU(0xffffffff,1) at PC=P detached and retained; the
// outer mret opens the CONSUME window (base depth); a SAME-PC DIVU(100,7) is
// then presented.  Correct B2 behaviour: the request is NOT equivalent, so it
// is an ordinary request (bg_same=0, armed=0, LoadEn=1) and completes with its
// own 14.  Pre-fix behaviour: the stale retained 0xffffffff is delivered.
// ===========================================================================
module tb_b2_late_mismatch;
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
  integer errors = 0, cyc;
  logic [31:0] rc;
  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask
  task chk; input [1023:0] nm; input cond;
    begin if (cond) $display("  PASS %0s", nm);
          else begin $display("  FAIL %0s", nm); errors = errors + 1; end
    end endtask
  task reset_dut;
    begin rst=0; en=0; ab=0; bs=0; bm=0; xr=0; te=0; accept=1; op=ALU_ADD; a=0; b=0; pc=0; mepc=0;
          repeat (2) tick(); rst = 1; tick(); end
  endtask
  task drive_div; input [31:0] d; input [31:0] v; input [31:0] ppc;
    begin en=1; op=ALU_DIVU; a=d; b=v; pc=ppc; #1; end endtask
  task drive_nondiv; input [31:0] ppc; begin en=0; op=ALU_ADD; pc=ppc; #1; end endtask
  task detach; begin ab=1; bs=1; #1; tick(); ab=0; bs=0; #1; end endtask
  task mret_to; input [31:0] addr; begin mepc=addr; bm=1; #1; tick(); bm=0; #1; end endtask

  initial begin
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_nondiv(32'h200);
    cyc = 0;
    while ((dut.div_remain > 6'd5) && (cyc < 80)) begin tick(); cyc = cyc + 1; end
    chk("late mismatch precondition: detached divider still busy", dut.div_busy === 1'b1);
    chk("late mismatch precondition: no retained payload", dut.bg_valid_q === 1'b0);
    mret_to(32'h100);
    chk("consume window open with remaining <=4", (dut.bg_state_q === 2'd3) &&
        (dut.bg_ntrap_q === 2'd1) && (dut.div_remain <= 6'd4));
    drive_div(32'd7, 32'd100, 32'h100);     // SAME PC, DIFFERENT operands
    chk("P2.1 not the consumer", dut.bg_same === 1'b0);
    chk("P2.2 not armed", dut.bg_consume_armed === 1'b0);
    chk("mismatch recognized", dut.bg_req_mism === 1'b1);
    chk("new request must not inherit old divider result", dut.bg_abort_stale === 1'b1);
    cyc = 0;
    while ((ready !== 1'b1) && (cyc < 120)) begin tick(); cyc = cyc + 1; end
    rc = result;
    $display("observed_result=%08h expected=0000000e", rc);
    drive_nondiv(32'h300);
    chk("P2.4 completes with its own 14", rc === 32'd14);
    if (errors == 0) $display("B2_LATE_MISMATCH_PASS");
    else $fatal(1, "B2_LATE_MISMATCH_FAIL errors=%0d", errors);
    $finish;
  end
  initial begin #300000; $fatal(1, "B2_LATE_MISMATCH_TIMEOUT"); end
endmodule
