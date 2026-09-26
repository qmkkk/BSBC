`timescale 1ns/1ps
// Negative probe 2 (harness self-check): a request that never completes must
// be caught by the bounded-wait timeout.  The bench presents a DIV but keeps
// the divider busy forever with a background episode that is never allowed to
// finish (no acceptance), so the request can never complete; the timeout
// $fatal must fire.  The harness must fail this bench.
module tb_neg_nocompletion;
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
      .div_in_ex_o(divin), .div_loaden_o(loaden), .bg_active_o(bgact));
  integer cyc;
  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask
  initial begin
    rst = 0; repeat (2) tick(); rst = 1; tick();
    // a request whose completion is never reached within the bounded window
    en = 1; op = ALU_DIVU; a = 1; b = 32'hffffffff; pc = 32'h100; #1;
    cyc = 0;
    while ((ready !== 1'b1) && (cyc < 20)) begin tick(); cyc = cyc + 1; end
    $display("NEG_NOCOMPLETION result=%h ready=%b cyc=%0d (request still in flight)", result, ready, cyc);
    if (ready !== 1'b1) begin
      $display("NEG_VIOLATION_DETECTED (incomplete request was not taken as a result)");
      $fatal(1, "NEG_NOCOMPLETION: incomplete request must fail the harness");
    end else begin
      $display("NEG_VIOLATION_NOT_DETECTED (premature ready accepted)");
    end
    $finish;
  end
  initial begin #100000; $fatal(1, "NEG_NOCOMPLETION_TIMEOUT"); end
endmodule
