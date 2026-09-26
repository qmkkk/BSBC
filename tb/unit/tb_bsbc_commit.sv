`timescale 1ns/1ps
// ===========================================================================
// Golden-v3 P1/P2-1 bench: EX/RF acceptance gating of a DIV/REM commit
// ===========================================================================
// Instantiates the real cv32e40p_ex_stage (FPU=0, pinned configuration) and
// drives a DIV through it.  Two sequences are checked:
//
//   1) normal completion with downstream backpressure (wb_ready_i = 0):
//      while the divider result is ready but the EX instruction is not
//      accepted, ex_valid_o / regfile_alu_we_fw_o must stay 0 (no retire,
//      no RF write, no forward commit) and the result must not change;
//      on acceptance the same cycle must commit waddr/wdata.
//
//   2) BSBC retained-consume path: after a detach + background retention +
//      mret, the re-executed DIV at the owner PC must deliver the retained
//      payload but must not commit it while the downstream path is stalled.
//
// The check "Accept = 0 => NoRFWrite && NoForwardCommit && NoRetire" is made
// on the real EX-stage outputs (regfile_alu_we_fw_o is the register-file write
// port B and the ID forwarding commit; ex_valid_o is the retire condition).
// ===========================================================================
module tb_bsbc_commit;
  import cv32e40p_pkg::*;
  import cv32e40p_apu_core_pkg::*;

  logic clk = 0;
  always #5 clk = ~clk;
  logic rst = 0;

  // ------------------------- ID-side stimulus -----------------------------
  alu_opcode_e alu_op = ALU_ADD;
  logic [31:0] alu_a = 0, alu_b = 0, alu_c = 0;
  logic        alu_en = 0;
  logic [ 4:0] bmask_a = 0, bmask_b = 0;
  logic [ 1:0] imm_vec_ext = 0, alu_vec_mode = 0;
  logic        alu_is_clpx = 0, alu_is_subrot = 0;
  logic [ 1:0] alu_clpx_shift = 0;
  mul_opcode_e mult_op = MUL_MAC32;
  logic [31:0] mult_a = 0, mult_b = 0, mult_c = 0;
  logic        mult_en = 0, mult_subword = 0;
  logic [ 1:0] mult_signed = 0;
  logic [ 4:0] mult_imm = 0;
  logic [31:0] dot_a = 0, dot_b = 0, dot_c = 0;
  logic [ 1:0] dot_signed = 0;
  logic        mult_clpx = 0;
  logic [ 1:0] mult_clpx_shift = 0;
  logic        mult_clpx_img = 0;
  logic [ 5:0] regfile_alu_waddr = 0;
  logic        regfile_alu_we = 0;
  logic        regfile_we = 0;
  logic [ 5:0] regfile_waddr = 0;
  logic        csr_access = 0;
  logic [31:0] csr_rdata = 0;
  logic        branch_in_ex = 0;
  logic        is_decoding = 1;
  logic        lsu_en = 0, lsu_ready_ex = 1, lsu_err = 0;
  logic [31:0] lsu_rdata = 0;
  logic        wb_ready = 1;
  logic        div_abort = 0;
  logic [31:0] pc_ex = 0, mepc = 0;
  logic        bg_start = 0, bg_mret = 0, bg_xret = 0, trap_enter = 0;
  // APU tie-offs (FPU=0 configuration)
  logic                        apu_en = 0;
  logic [APU_WOP_CPU-1:0]      apu_op = '0;
  logic [1:0]                  apu_lat = '0;
  logic [APU_NARGS_CPU-1:0][31:0] apu_operands = '0;
  logic [5:0]                  apu_waddr = '0;
  logic [APU_NDSFLAGS_CPU-1:0] apu_flags = '0;
  logic [2:0][5:0]             apu_read_regs = '0;
  logic [2:0]                  apu_read_regs_valid = '0;
  logic [1:0][5:0]             apu_write_regs = '0;
  logic [1:0]                  apu_write_regs_valid = '0;
  logic                        apu_gnt = 0, apu_rvalid = 0;
  logic [31:0]                 apu_result = 0;

  // ------------------------------- outputs --------------------------------
  logic        mult_multicycle, fpu_fflags_we;
  logic        apu_read_dep, apu_write_dep;
  logic        apu_perf_type, apu_perf_cont, apu_perf_wb;
  logic        apu_busy, apu_ready_wb;
  logic        apu_req;
  logic [APU_NARGS_CPU-1:0][31:0] apu_operands_o;
  logic [APU_WOP_CPU-1:0]         apu_op_o;
  logic [ 5:0] regfile_waddr_wb;
  logic        regfile_we_wb;
  logic [31:0] regfile_wdata_wb;
  logic [ 5:0] regfile_alu_waddr_fw;
  logic        regfile_alu_we_fw;
  logic [31:0] regfile_alu_wdata_fw;
  logic [31:0] jump_target;
  logic        branch_decision;
  logic        ex_ready, ex_valid;
  logic        div_busy, div_in_ex, div_loaden, bg_active, bg_detach, bg_accept;

  cv32e40p_ex_stage #(.FPU(0)) dut (
      .clk(clk), .rst_n(rst),
      .alu_operator_i(alu_op), .alu_operand_a_i(alu_a), .alu_operand_b_i(alu_b),
      .alu_operand_c_i(alu_c), .alu_en_i(alu_en),
      .bmask_a_i(bmask_a), .bmask_b_i(bmask_b),
      .imm_vec_ext_i(imm_vec_ext), .alu_vec_mode_i(alu_vec_mode),
      .alu_is_clpx_i(alu_is_clpx), .alu_is_subrot_i(alu_is_subrot),
      .alu_clpx_shift_i(alu_clpx_shift),
      .mult_operator_i(mult_op), .mult_operand_a_i(mult_a), .mult_operand_b_i(mult_b),
      .mult_operand_c_i(mult_c), .mult_en_i(mult_en),
      .mult_sel_subword_i(mult_subword), .mult_signed_mode_i(mult_signed),
      .mult_imm_i(mult_imm),
      .mult_dot_op_a_i(dot_a), .mult_dot_op_b_i(dot_b), .mult_dot_op_c_i(dot_c),
      .mult_dot_signed_i(dot_signed), .mult_is_clpx_i(mult_clpx),
      .mult_clpx_shift_i(mult_clpx_shift), .mult_clpx_img_i(mult_clpx_img),
      .mult_multicycle_o(mult_multicycle), .fpu_fflags_we_o(fpu_fflags_we),
      .apu_en_i(apu_en), .apu_op_i(apu_op), .apu_lat_i(apu_lat),
      .apu_operands_i(apu_operands), .apu_waddr_i(apu_waddr), .apu_flags_i(apu_flags),
      .apu_read_regs_i(apu_read_regs), .apu_read_regs_valid_i(apu_read_regs_valid),
      .apu_read_dep_o(apu_read_dep),
      .apu_write_regs_i(apu_write_regs), .apu_write_regs_valid_i(apu_write_regs_valid),
      .apu_write_dep_o(apu_write_dep),
      .apu_perf_type_o(apu_perf_type), .apu_perf_cont_o(apu_perf_cont),
      .apu_perf_wb_o(apu_perf_wb), .apu_busy_o(apu_busy), .apu_ready_wb_o(apu_ready_wb),
      .apu_req_o(apu_req), .apu_gnt_i(apu_gnt),
      .apu_operands_o(apu_operands_o), .apu_op_o(apu_op_o),
      .apu_rvalid_i(apu_rvalid), .apu_result_i(apu_result),
      .lsu_en_i(lsu_en), .lsu_rdata_i(lsu_rdata),
      .branch_in_ex_i(branch_in_ex),
      .regfile_alu_waddr_i(regfile_alu_waddr), .regfile_alu_we_i(regfile_alu_we),
      .regfile_we_i(regfile_we), .regfile_waddr_i(regfile_waddr),
      .csr_access_i(csr_access), .csr_rdata_i(csr_rdata),
      .regfile_waddr_wb_o(regfile_waddr_wb), .regfile_we_wb_o(regfile_we_wb),
      .regfile_wdata_wb_o(regfile_wdata_wb),
      .regfile_alu_waddr_fw_o(regfile_alu_waddr_fw),
      .regfile_alu_we_fw_o(regfile_alu_we_fw),
      .regfile_alu_wdata_fw_o(regfile_alu_wdata_fw),
      .jump_target_o(jump_target), .branch_decision_o(branch_decision),
      .is_decoding_i(is_decoding), .lsu_ready_ex_i(lsu_ready_ex), .lsu_err_i(lsu_err),
      .ex_ready_o(ex_ready), .ex_valid_o(ex_valid), .wb_ready_i(wb_ready),
      .div_abort_i(div_abort), .div_busy_o(div_busy),
      .pc_ex_i(pc_ex), .bg_start_i(bg_start), .bg_mret_i(bg_mret),
      .bg_xret_i(bg_xret), .mepc_i(mepc),
      .div_in_ex_o(div_in_ex), .div_loaden_o(div_loaden),
      .bg_active_o(bg_active), .bg_detach_o(bg_detach),
      .trap_enter_i(trap_enter), .bg_accept_o(bg_accept)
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
      rst = 0; alu_en = 0; alu_op = ALU_ADD; regfile_alu_we = 0;
      regfile_alu_waddr = 0; lsu_ready_ex = 1; wb_ready = 1;
      div_abort = 0; bg_start = 0; bg_mret = 0; bg_xret = 0; trap_enter = 0;
      pc_ex = 0; mepc = 0;
      repeat (2) tick();
      rst = 1;
      tick();
    end
  endtask

  task drive_div;
    input [31:0] pa;
    input [31:0] pb;
    input [31:0] ppc;
    begin
      alu_en = 1; alu_op = ALU_DIVU; alu_a = pa; alu_b = pb; pc_ex = ppc;
      regfile_alu_we = 1; regfile_alu_waddr = 6'd5;
      #1;
    end
  endtask

  task wait_finish;
    input integer limit;
    begin
      cyc = 0;
      while ((dut.alu_i.div_finish !== 1'b1) && (cyc < limit)) begin
        tick();
        cyc = cyc + 1;
      end
    end
  endtask

  // -------------------------------------------------------------------------
  initial begin
    // -----------------------------------------------------------------
    $display("=== C1: normal DIV completion is gated by EX acceptance");
    reset_dut();
    wb_ready = 0;                       // downstream backpressure from the start
    drive_div(32'd7, 32'd100, 32'h100); // drive_div(divisor, dividend) => 100/7 = 14
    wait_finish(100);
    #1;
    chk("C1.1 reached FINISH", dut.alu_i.div_finish === 1'b1);
    chk("C1.2 divider result valid (14)", dut.alu_i.result_div === 32'd14);
    chk("C1.3 not accepting: ex_valid=0", ex_valid === 1'b0);
    chk("C1.4 not accepting: no RF write / forward commit", regfile_alu_we_fw === 1'b0);
    chk("C1.5 not accepting: ex_ready=0 (instruction stays in EX)", ex_ready === 1'b0);
    chk("C1.6 data path still carries the result (no garbage)", regfile_alu_wdata_fw === 32'd14);
    repeat (3) tick();
    chk("C1.7 backpressure holds: still no commit", (regfile_alu_we_fw === 1'b0) && (ex_valid === 1'b0));
    wb_ready = 1;
    #1;
    chk("C1.8 acceptance: retire", ex_valid === 1'b1);
    chk("C1.9 acceptance: RF write / forward commit", regfile_alu_we_fw === 1'b1);
    chk("C1.10 commit address = rd", regfile_alu_waddr_fw === 6'd5);
    chk("C1.11 commit data = 14", regfile_alu_wdata_fw === 32'd14);

    // -----------------------------------------------------------------
    $display("=== C2: lsu_ready_ex backpressure has the same effect");
    reset_dut();
    lsu_ready_ex = 0;
    drive_div(32'd7, 32'd100, 32'h100);
    wait_finish(100);
    #1;
    chk("C2.1 FINISH reached", dut.alu_i.div_finish === 1'b1);
    chk("C2.2 no commit while lsu_ready_ex=0", (regfile_alu_we_fw === 1'b0) && (ex_valid === 1'b0));
    lsu_ready_ex = 1;
    #1;
    chk("C2.3 commit on acceptance", (regfile_alu_we_fw === 1'b1) && (ex_valid === 1'b1));

    // -----------------------------------------------------------------
    $display("=== C3: BSBC retained consume is gated by EX acceptance");
    reset_dut();
    // create the episode with the longest division (0xffffffff / 1)
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    chk("C3.1 episode created by the controller detach",
        (div_in_ex === 1'b1) && (div_busy === 1'b1));
    div_abort = 1; bg_start = 1; #1;
    chk("C3.2 detach accepted in this cycle", (bg_detach === 1'b1) && (div_in_ex === 1'b1));
    tick(); div_abort = 0; bg_start = 0; #1;
    chk("C3.2b episode live after the detach edge", bg_active === 1'b1);
    // EX refilled with a non-DIV instruction
    alu_en = 0; alu_op = ALU_ADD; regfile_alu_we = 0; pc_ex = 32'h200; #1;
    cyc = 0;
    while ((dut.alu_i.bg_valid_q !== 1'b1) && (cyc < 100)) begin
      tick();
      cyc = cyc + 1;
    end
    chk("C3.3 background result retained", dut.alu_i.bg_result_q === 32'hffffffff);
    mepc = 32'h100; bg_mret = 1; #1; tick(); bg_mret = 0; #1;
    chk("C3.4 consume window open", dut.alu_i.bg_after_mret_q === 1'b1);
    // re-execute the owner DIV with the ORIGINAL operands (B2 equivalence);
    // downstream stalls
    wb_ready = 0;
    drive_div(32'd1, 32'hffffffff, 32'h100);
    #1;
    chk("C3.5 re-executed DIV identifies the retained owner",
        (dut.alu_i.bg_same === 1'b1) && (dut.alu_i.bg_consume_armed === 1'b1));
    chk("C3.6 retained payload selected", regfile_alu_wdata_fw === 32'hffffffff);
    chk("C3.7 backpressure: no commit", (regfile_alu_we_fw === 1'b0) && (ex_valid === 1'b0));
    repeat (3) tick();
    chk("C3.8 backpressure: no consume, slot held",
        (dut.alu_i.bg_consume === 1'b0) && (dut.alu_i.bg_valid_q === 1'b1));
    chk("C3.9 backpressure: still no commit", (regfile_alu_we_fw === 1'b0) && (ex_valid === 1'b0));
    wb_ready = 1; #1;
    chk("C3.10 acceptance: consume delivered", dut.alu_i.bg_consume === 1'b1);
    chk("C3.11 acceptance: commit retained value",
        (regfile_alu_we_fw === 1'b1) && (ex_valid === 1'b1) &&
        (regfile_alu_wdata_fw === 32'hffffffff) && (regfile_alu_waddr_fw === 6'd5));
    tick();
    alu_en = 0; alu_op = ALU_ADD; regfile_alu_we = 0; pc_ex = 32'h204; #1;
    chk("C3.12 slot released after real acceptance", dut.alu_i.bg_state_q === 2'd0);
    chk("C3.13 payload dropped", dut.alu_i.bg_valid_q === 1'b0);

    // -----------------------------------------------------------------
    $display("=== C5: non-equivalent same-PC request recomputes (B2)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    div_abort = 1; bg_start = 1; #1; tick(); div_abort = 0; bg_start = 0; #1;
    alu_en = 0; alu_op = ALU_ADD; regfile_alu_we = 0; pc_ex = 32'h200; #1;
    cyc = 0;
    while ((dut.alu_i.bg_valid_q !== 1'b1) && (cyc < 100)) begin tick(); cyc = cyc + 1; end
    mepc = 32'h100; bg_mret = 1; #1; tick(); bg_mret = 0; #1;
    chk("C5.0 consume window open", dut.alu_i.bg_after_mret_q === 1'b1);
    drive_div(32'd7, 32'd100, 32'h100);      // SAME PC, DIFFERENT operands
    #1;
    chk("C5.1 mismatch detected", dut.alu_i.bg_req_mism === 1'b1);
    chk("C5.2 not the consumer", dut.alu_i.bg_same === 1'b0);
    chk("C5.3 stale payload not selected (bg_result_sel=0)",
        dut.alu_i.bg_result_sel === 1'b0);
    cyc = 0;
    while ((dut.alu_i.div_finish !== 1'b1) && (cyc < 100)) begin tick(); cyc = cyc + 1; end
    chk("C5.4 mismatch request completed", dut.alu_i.div_finish === 1'b1);
    chk("C5.5 mismatch request computed its own 14",
        regfile_alu_wdata_fw === 32'd14);
    chk("C5.6 episode invalidated",
        (dut.alu_i.bg_state_q === 2'd0) && (dut.alu_i.bg_valid_q === 1'b0));

    // -----------------------------------------------------------------
    $display("=== C4: detach under wb_ready back-pressure must eject the EX DIV (B1)");
    reset_dut();
    drive_div(32'd1, 32'hffffffff, 32'h100);   // DIV in EX, divider busy
    repeat (3) tick();
    wb_ready = 0;                              // downstream back-pressure (pending load response)
    div_abort = 1; bg_start = 1; #1;
    chk("C4.1 abort cycle reports EX ready despite wb_ready=0 (eject enable)",
        ex_ready === 1'b1);
    chk("C4.2 commit acceptance stays gated (bg_accept=0)",
        bg_accept === 1'b0);
    chk("C4.3 no RF write in the abort cycle",
        regfile_alu_we_fw === 1'b0);
    chk("C4.4 no retire in the abort cycle",
        ex_valid === 1'b0);
    chk("C4.5 detach accepted in the abort cycle", bg_detach === 1'b1);
    tick(); div_abort = 0; bg_start = 0; wb_ready = 1; #1;
    chk("C4.5b episode live after the eject edge", bg_active === 1'b1);
    // model the id_stage eject: the EX is refilled with a non-DIV bubble
    alu_en = 0; alu_op = ALU_ADD; regfile_alu_we = 0; pc_ex = 32'h200; #1;
    chk("C4.6 episode survives the eject",
        (dut.alu_i.bg_state_q === 2'd1) && (dut.alu_i.bg_issue_q === 1'b0));
    chk("C4.7 divider owns the detached work", dut.alu_i.div_busy === 1'b1);
    // let the background finish and consume normally (sanity)
    cyc = 0;
    while ((dut.alu_i.bg_valid_q !== 1'b1) && (cyc < 100)) begin tick(); cyc = cyc + 1; end
    chk("C4.8 retained payload captured", dut.alu_i.bg_result_q === 32'hffffffff);
    mepc = 32'h100; bg_mret = 1; #1; tick(); bg_mret = 0; #1;
    alu_en = 1; alu_op = ALU_DIVU; alu_a = 1; alu_b = 32'hffffffff; pc_ex = 32'h100;
    regfile_alu_we = 1; regfile_alu_waddr = 6'd5; #1;
    chk("C4.9 consumer armed", dut.alu_i.bg_consume_armed === 1'b1);
    chk("C4.10 retained value delivered", regfile_alu_wdata_fw === 32'hffffffff);
    tick();
    alu_en = 0; alu_op = ALU_ADD; regfile_alu_we = 0; pc_ex = 32'h208; #1;
    chk("C4.11 slot released", dut.alu_i.bg_state_q === 2'd0);

    // -----------------------------------------------------------------
    if (errors == 0) $display("GOLDEN_V3_COMMIT_PASS");
    else $display("GOLDEN_V3_COMMIT_FAIL errors=%0d", errors);
    $finish;
  end

  initial begin
    #200000;
    $display("GOLDEN_V3_COMMIT_TIMEOUT");
    $finish;
  end
endmodule
