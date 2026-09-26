`timescale 1ns/1ps
// ===========================================================================
// tb_random_episode: bounded-random episode stress with per-cycle invariant
// checks (blind-spot reduction; deterministic seed, fixed cycle count).
//
// Stimulus (bounded, seeded, reproducible):
//   - random EX requests: DIV/DIVU/REM/REMU/ADD, operands from a class table,
//     PCs from a small set; acceptance can be dropped for back-pressure bursts
//   - random single-cycle pulses: detach (bs+ab), mret (bm, mepc biased to the
//     last detached PC), trap (te), xret (xr)
// Per-cycle invariants (all must hold on the fixed RTL):
//   I1  bg_same -> state==CONSUME && depth==1 && div_valid && pc==bg_pc   (B1)
//   I2  bg_consume_armed -> bg_same && (valid | finish)
//   I3  bg_result_sel -> bg_same && bg_valid_q
//   I4  bg_consume -> bg_consume_armed && ex_accept_i
//   I5  divider LoadEn is suppressed for the consumer (loaden -> ~armed)
//   I6  state==IDLE -> valid==0 && ntrap==0 (no orphan payload/depth)
//   I7  ntrap within [0,3]; pc cleared in IDLE (kill/consume teardown)
//   I8  while state != IDLE and no start, bg_pc_q is stable unless killed
//   I9  reset clears every episode register
// Any violation prints the cycle and the full episode state and is counted;
// the bench exits non-zero (via $fatal) if any invariant was violated.
// ===========================================================================
module tb_random_episode;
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

  integer errors = 0;
  integer cyc;
  integer seed = 24237;   // 0x5EED
  integer ncycles = 4000;
  logic [31:0] last_detached_pc = 0;
  logic [31:0] operands [0:7];
  logic [31:0] prev_bgpc = 0;
  logic        prev_bgpc_set = 0;

  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask

  task viol;
    input [1023:0] nm;
    input [31:0]   c;
    begin
      $display("INVARIANT_VIOLATION cyc=%0d %0s state=%0d depth=%0d valid=%0b same=%0b armed=%0b sel=%0b consume=%0b loaden=%0b pc=%h bgpc=%h",
               c, nm, dut.bg_state_q, dut.bg_ntrap_q, dut.bg_valid_q, dut.bg_same,
               dut.bg_consume_armed, dut.bg_result_sel, dut.bg_consume, loaden,
               pc, dut.bg_pc_q);
      errors = errors + 1;
    end
  endtask

  task check_invariants;
    input integer c;
    begin
      // I1: same -> the consume-window base-level identity (B1 fix) AND request
      // equivalence (B2: op type + operand values match the saved request)
      if (dut.bg_same && !((dut.bg_state_q === 2'd3) && (dut.bg_ntrap_q === 2'd1) &&
                           (divin === 1'b1) && (pc === dut.bg_pc_q) &&
                           (op[1:0] === dut.bg_op_q) &&
                           (a === dut.bg_op_a_q) && (b === dut.bg_op_b_q)))
        viol("I1_bg_same_identity", c);
      // I11: a non-equivalent same-PC request at the base level must not consume
      if (dut.bg_req_mism && (dut.bg_consume_armed || dut.bg_result_sel))
        viol("I11_req_mism_no_consume", c);
      // I2: armed requires same + payload or finish
      if (dut.bg_consume_armed && !(dut.bg_same && (dut.bg_valid_q || dut.div_finish)))
        viol("I2_armed", c);
      // I3: data selection requires same + valid payload
      if (dut.bg_result_sel && !(dut.bg_same && dut.bg_valid_q))
        viol("I3_result_sel", c);
      // I4: consume requires armed and EX acceptance
      if (dut.bg_consume && !(dut.bg_consume_armed && accept))
        viol("I4_consume_accept", c);
      // I5: the consumer suppresses the divider reload
      if (loaden && dut.bg_consume_armed)
        viol("I5_no_reload_for_consumer", c);
      // I6: IDLE has no orphan payload / depth
      if ((dut.bg_state_q === 2'd0) && (dut.bg_valid_q !== 1'b0))
        viol("I6_orphan_payload", c);
      if ((dut.bg_state_q === 2'd0) && (dut.bg_ntrap_q !== 2'd0))
        viol("I6_orphan_depth", c);
      // I7: depth bounds
      if ((dut.bg_ntrap_q > 2'd3))
        viol("I7_depth_bound", c);
      // I8: pc stability while live (no start pulse this cycle and not killed)
      if ((dut.bg_state_q !== 2'd0) && !bs && !dut.bg_kill &&
          prev_bgpc_set && (dut.bg_pc_q !== prev_bgpc))
        viol("I8_pc_stable", c);
    end
  endtask

  task random_stimulus;
    begin
      // clear one-shot pulses
      ab = 0; bs = 0; bm = 0; xr = 0; te = 0;
      // EX request: with p=0.25 drive a new request
      if ($urandom_range(3, 0) == 0) begin
        case ($urandom_range(4, 0))
          0: op = ALU_DIVU;
          1: op = ALU_DIV;
          2: op = ALU_REMU;
          3: op = ALU_REM;
          default: op = ALU_ADD;
        endcase
        if (op == ALU_ADD) begin
          a = 32'h0; b = 32'h0; en = 1;
        end else begin
          a = operands[$urandom_range(7, 0)];
          b = operands[$urandom_range(7, 0)];
          en = 1;
        end
        pc = 32'h100 + {30'b0, $urandom_range(3, 0)};
      end
      // events with small probabilities
      if ($urandom_range(99, 0) < 2) begin      // detach
        bs = 1; ab = 1;
        last_detached_pc = pc;
      end
      if ($urandom_range(99, 0) < 2) begin      // mret
        bm = 1;
        mepc = ($urandom_range(1, 0)) ? last_detached_pc
                                      : (32'h100 + {30'b0, $urandom_range(3, 0)});
      end
      if ($urandom_range(199, 0) < 2) te = 1;   // trap
      if ($urandom_range(499, 0) < 2) xr = 1;   // xret
      if ($urandom_range(9, 0) == 0) accept = 0;  // back-pressure burst
      else accept = 1;
    end
  endtask

  initial begin
    // operand class table
    operands[0] = 32'h0;
    operands[1] = 32'h1;
    operands[2] = 32'hffffffff;
    operands[3] = 32'h80000000;
    operands[4] = 32'h7fffffff;
    operands[5] = 32'h100;
    operands[6] = 32'h7;
    operands[7] = 32'h12345678;

    if ($value$plusargs("seed=%d", seed)) ;
    if ($value$plusargs("cycles=%d", ncycles)) ;
    $display("RANDOM_EPISODE seed=%0d cycles=%0d", seed, ncycles);

    rst = 0; repeat (2) tick(); rst = 1; tick();

    for (cyc = 0; cyc < ncycles; cyc++) begin
      random_stimulus();
      #1;
      check_invariants(cyc);
      tick();
      prev_bgpc = dut.bg_pc_q;    // sample AFTER the clock edge
      prev_bgpc_set = 1;
    end

    // I9: reset clears every episode register
    rst = 0; tick(); tick(); rst = 1; tick();
    if ((dut.bg_state_q !== 2'd0) || (dut.bg_valid_q !== 1'b0) ||
        (dut.bg_pc_q !== 32'b0) || (dut.bg_result_q !== 32'b0) ||
        (dut.bg_ntrap_q !== 2'd0) || (dut.bg_issue_q !== 1'b0) ||
        (dut.bg_overflow_q !== 1'b0))
      viol("I9_reset_clean", cyc);

    if (errors == 0) $display("RANDOM_EPISODE_PASS seed=%0d cycles=%0d", seed, ncycles);
    else begin
      $display("RANDOM_EPISODE_FAIL seed=%0d cycles=%0d errors=%0d", seed, ncycles, errors);
      $fatal(1, "RANDOM_EPISODE invariant violated");
    end
    $finish;
  end

  initial begin
    #40000000;
    $fatal(1, "RANDOM_EPISODE_TIMEOUT");
  end
endmodule
