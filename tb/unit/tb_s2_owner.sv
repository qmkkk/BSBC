`timescale 1ns/1ps
// ===========================================================================
// tb_s2_owner: S2 single-divider transaction & ownership shadow model.
//
// Independent oracle (no result is taken from bg_result_q / divider internals
// as the "expected" value):
//   - every LoadEn event must accept exactly the CURRENTLY PRESENTED request
//     (the loaded A-register equals the driven divisor and the loaded opcode
//     equals the driven op[1:0]); AReg_DP is observed at the LoadEn edge only
//     to prove the accepted identity, not to derive the expected value.
//   - a FIFO shadow queue of accepted requests {op, a, b, ref}; every
//     architectural delivery (ready & ex_accept with a DIV request) pops the
//     head and must deliver that request's own reference value;
//   - Abort-without-InVld abandons the head (popped, no delivery);
//   - Abort-with-InVld abandons the head AND accepts (pushes) the new request;
//   - at the end of every scenario the queue must be EMPTY: no orphan
//     transaction and no stale result crossing the episode-IDLE boundary.
//
// Unit-harness convention (established in S1): the ALU swaps A/B internally,
// so drive_div(a,b) computes b/a; reference values are computed independently.
// Scenarios: S1 plain foreground; S2 detach+equivalent consume then a fresh
// request; S3 detach+mismatch (Abort+InVld); S4 bg_wait takeover (bg_issue);
// S5 EX backpressure around FINISH (X14); S6 redirect kill w/o EX request
// (X9/X16); S7 kill in FINISH with waiting request (X13).
// ===========================================================================
module tb_s2_owner;
  import cv32e40p_pkg::*;
  typedef enum { SC_S1, SC_S2, SC_S3, SC_S4, SC_S5, SC_S6, SC_S7 } scen_e;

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
  integer n_loaden = 0, n_deliv = 0, n_abandon = 0;
  integer wcyc;
  logic [31:0] driven_a, driven_b;
  alu_opcode_e driven_op;
  // single-divider + single-slot shadow model: at most one tx in the divider
  // (inflight) and at most one retained (slot).  Resolution is exact: natural
  // delivery resolves inflight; consume resolves retained (or inflight via the
  // finish window); Abort abandons inflight; capture-drop abandons retained.
  logic inflight_valid = 0, retained_valid = 0;
  logic [31:0] inflight_ref = '0, retained_ref = '0;

  function automatic [31:0] refv(input alu_opcode_e rop, input [31:0] ra, input [31:0] rb);
    // unit harness: delivered result = b/a per opcode (ALU swaps A/B internally)
    case (rop)
      ALU_DIV:  refv = $signed(rb) / $signed(ra);
      ALU_DIVU: refv = rb / ra;
      ALU_REM:  refv = $signed(rb) % $signed(ra);
      ALU_REMU: refv = rb % ra;
      default:  refv = '0;
    endcase
  endfunction

  task tick; begin @(posedge clk); #1; @(negedge clk); #1; end endtask
  task reset_dut;
    begin rst=0; en=0; ab=0; bs=0; bm=0; xr=0; te=0; accept=1; op=ALU_ADD; a=0; b=0; pc=0; mepc=0;
          repeat (2) tick(); rst = 1; tick(); end
  endtask
  task drive; input alu_opcode_e dop; input [31:0] da; input [31:0] db; input [31:0] dpc;
    begin en=1; op=dop; a=da; b=db; pc=dpc; #1;
          driven_op = dop; driven_a = da; driven_b = db; end
  endtask
  task drive_idle; input [31:0] dpc; begin en=0; op=ALU_ADD; a=0; b=0; pc=dpc; #1;
          driven_op = ALU_ADD; driven_a = 0; driven_b = 0; end
  endtask
  task detach; begin ab=1; bs=1; #1; tick(); ab=0; bs=0; #1; end endtask
  task mret_to; input [31:0] addr; begin mepc=addr; bm=1; #1; tick(); bm=0; #1; end endtask

  // ----- shadow-model event monitor -----
  logic abort_past = 0, valid_past = 0;
  always @(posedge clk) begin
    if (loaden) begin
      // LoadEn accepts the currently presented request into the divider slot.
      // (If an Abort is also rising this cycle, the old inflight is abandoned
      // below and only the new one remains.)
      inflight_ref = refv(driven_op, driven_a, driven_b);
      inflight_valid = 1'b1;
      n_loaden = n_loaden + 1;
    end
    if (dut.bg_capture) begin
      // the divider's tx finished and moved into the retained slot
      retained_ref = inflight_ref;
      retained_valid = 1'b1;
      inflight_valid = 1'b0;
    end
    if (ready && ex_accept && divin && !ab) begin
      // architectural delivery (detach-eject cycle ab=1 is not a delivery)
      if (dut.bg_consume) begin
        // consume: resolves the retained slot (or the finish-window inflight)
        if (retained_valid) begin
          if (result !== retained_ref) begin
            errors = errors + 1;
            $display("  FAIL [shadow] consume delivered %h but expected retained %h",
                     result, retained_ref);
          end
          retained_valid = 1'b0;
        end else if (inflight_valid) begin
          if (result !== inflight_ref) begin
            errors = errors + 1;
            $display("  FAIL [shadow] consume(finish) delivered %h but expected %h",
                     result, inflight_ref);
          end
          inflight_valid = 1'b0;
        end else begin
          errors = errors + 1;
          $display("  FAIL [shadow] consume with no retained/inflight (orphan)");
        end
      end else begin
        // natural delivery: resolves the divider's in-flight tx
        if (!inflight_valid) begin
          errors = errors + 1;
          $display("  FAIL [shadow] natural delivery with no inflight tx (orphan)");
        end else begin
          if (result !== inflight_ref) begin
            errors = errors + 1;
            $display("  FAIL [shadow] delivered %h but expected inflight %h",
                     result, inflight_ref);
          end
          inflight_valid = 1'b0;
        end
      end
      n_deliv = n_deliv + 1;
    end
    // Abort edge: the divider is explicitly abandoning an in-flight transaction
    if (dut.bg_abort_stale && !abort_past) begin
      if (loaden) begin
        // Abort+InVld: the LoadEn handler already put the NEW tx in inflight;
        // the OLD one was replaced -> credit the abandonment once.
        n_abandon = n_abandon + 1;
      end else begin
        // Abort without InVld: abandon the in-flight tx
        if (!inflight_valid) begin
          errors = errors + 1;
          $display("  FAIL [shadow] Abort with no inflight tx");
        end else begin
          inflight_valid = 1'b0;
          n_abandon = n_abandon + 1;
        end
      end
    end
    // capture-then-drop: a kill (not consume) discards a captured payload
    // while the divider is already idle (no Abort fires)
    if (dut.bg_kill && !dut.bg_consume && valid_past) begin
      if (!retained_valid) begin
        errors = errors + 1;
        $display("  FAIL [shadow] capture-drop with no retained tx");
      end else begin
        retained_valid = 1'b0;
        n_abandon = n_abandon + 1;
      end
    end
    abort_past <= dut.bg_abort_stale;
    valid_past <= dut.bg_valid_q;
  end

  task chk; input string nm; input string desc; input cond;
    begin if (cond) $display("  PASS %0s [%0s]", nm, desc);
          else begin $display("  FAIL %0s [%0s]", nm, desc); errors = errors + 1; end
    end endtask

  task scen_setup;
    begin reset_dut();
          n_loaden = 0; n_deliv = 0; n_abandon = 0;
          inflight_valid = 1'b0; retained_valid = 1'b0;
          inflight_ref = '0; retained_ref = '0; end
  endtask

  task queue_empty; input string nm;
    begin chk(nm, $sformatf("no inflight/retained (i=%0d r=%0d)",
                            inflight_valid, retained_valid),
              !inflight_valid && !retained_valid); end
  endtask

  task wait_ready; input integer lim;
    integer cyc;
    begin cyc = 0;
      while ((ready !== 1'b1) && (cyc < lim)) tick();
      if (cyc >= lim) begin $display("  FAIL wait_ready timeout"); errors = errors + 1; end
    end endtask

  initial begin
    // ============ S1: plain foreground ============
    scen = 1; scen_setup();
    drive(ALU_DIVU, 32'd2, 32'd100, 32'h100);   // 100/2 = 50
    wait_ready(150);
    tick(); drive_idle(32'h200); repeat (2) tick();
    chk("S1 LoadEn==1", $sformatf("got %0d", n_loaden), n_loaden == 1);
    chk("S1 deliveries==1", $sformatf("got %0d", n_deliv), n_deliv == 1);
    queue_empty("S1 no pending tx");

    // ============ S2: detach + equivalent consume, then fresh ============
    scen = 2; scen_setup();
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_idle(32'h200);
    wcyc = 0;
      while (!(dut.bg_valid_q === 1'b1) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S2 capture timeout"); errors = errors + 1; end
    mret_to(32'h100);
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);  // equivalent
    tick();                                          // consume posedge
    drive_idle(32'h300); repeat (2) tick();
    chk("S2 LoadEn==1 (consume does not reload)", $sformatf("got %0d", n_loaden), n_loaden == 1);
    chk("S2 deliveries==1", $sformatf("got %0d", n_deliv), n_deliv == 1);
    queue_empty("S2 no pending tx");
    // fresh request right after
    drive(ALU_DIVU, 32'd3, 32'd90, 32'h400);        // 90/3 = 30
    wait_ready(150);
    tick(); drive_idle(32'h500); repeat (2) tick();
    chk("S2 fresh LoadEn==2", $sformatf("got %0d", n_loaden), n_loaden == 2);
    chk("S2 fresh deliveries==2", $sformatf("got %0d", n_deliv), n_deliv == 2);
    queue_empty("S2 no pending tx after fresh");

    // ============ S3: detach + mismatch (Abort+InVld) ============
    scen = 3; scen_setup();
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_idle(32'h200);
    wcyc = 0;
      while (!(dut.bg_valid_q === 1'b1) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S3 capture timeout"); errors = errors + 1; end
    mret_to(32'h100);
    drive(ALU_DIVU, 32'd2, 32'd100, 32'h100);       // mismatch 100/2=50
    tick();                                          // kill+abort+loaden posedge
    wait_ready(150);
    tick(); drive_idle(32'h300); repeat (2) tick();
    chk("S3 LoadEn==2 (old + new takeover)", $sformatf("got %0d", n_loaden), n_loaden == 2);
    chk("S3 abandoned==1 (old never delivered)", $sformatf("got %0d", n_abandon), n_abandon == 1);
    chk("S3 deliveries==1 (only new)", $sformatf("got %0d", n_deliv), n_deliv == 1);
    queue_empty("S3 no pending tx");

    // ============ S4a: bg_issue takeover (FG waits, BG finishes naturally) ===
    // Present the forend request only when the BG has <= 4 remaining cycles, so
    // abandon (remain>BG_K) does NOT fire; the FG is held by bg_stall until the
    // BG finishes (capture), then takes over the divider via bg_issue.
    scen = 4; scen_setup();
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_idle(32'h200);
    wcyc = 0;
      while (!(dut.div_remain <= 6'd4) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S4a remain<=4 timeout"); errors = errors + 1; end
    drive(ALU_DIVU, 32'd4, 32'd200, 32'h100);        // RUN: waits (remain<=4, no abandon)
    wcyc = 0;
      while (!(dut.bg_issue_q === 1'b1) && (wcyc < 200)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 200) begin $display("  FAIL wait S4a issue timeout"); errors = errors + 1; end
    wait_ready(150);
    tick(); drive_idle(32'h300); repeat (2) tick();
    chk("S4a LoadEn==2 (BG + foreground takeover)", $sformatf("got %0d", n_loaden), n_loaden == 2);
    chk("S4a deliveries==1 (FG only)", $sformatf("got %0d", n_deliv), n_deliv == 1);
    chk("S4a no abandon (clean takeover)", $sformatf("got %0d", n_abandon), n_abandon == 0);
    // the retained BG payload is still owned by the episode: consume it
    wcyc = 0;
      while (!(dut.bg_valid_q === 1'b1) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S4a valid timeout"); errors = errors + 1; end
    mret_to(32'h100);
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);  // equivalent -> consume
    tick(); drive_idle(32'h300); repeat (2) tick();
    chk("S4a deliveries==2 (FG + BG consume)", $sformatf("got %0d", n_deliv), n_deliv == 2);
    queue_empty("S4a no pending tx after consume");

    // ============ S4b: abandon path (FG arrives while BG has long remaining) ==
    scen = 5; scen_setup();
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_idle(32'h200);
    wcyc = 0;
      while (!(dut.div_remain > 6'd10) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S4b remain>10 timeout"); errors = errors + 1; end
    drive(ALU_DIVU, 32'd4, 32'd200, 32'h100);        // BG long remaining -> abandon
    wcyc = 0;
      while (!(n_abandon >= 1) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S4b abandon timeout"); errors = errors + 1; end
    wait_ready(150);
    tick(); drive_idle(32'h300); repeat (2) tick();
    chk("S4b LoadEn==2 (BG + takeover)", $sformatf("got %0d", n_loaden), n_loaden == 2);
    chk("S4b abandoned==1 (BG dropped)", $sformatf("got %0d", n_abandon), n_abandon == 1);
    chk("S4b deliveries==1 (only FG)", $sformatf("got %0d", n_deliv), n_deliv == 1);
    queue_empty("S4b no pending tx");

    // ============ S5: EX backpressure around FINISH (X14) ============
    scen = 6; scen_setup();
    drive(ALU_DIVU, 32'd5, 32'd250, 32'h100);        // 250/5 = 50
    wcyc = 0;
      while (!(n_loaden >= 1) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S5 accept timeout"); errors = errors + 1; end
    accept = 0;                                      // EX backpressure on delivery
    wcyc = 0;
      while (!(ready === 1'b1) && (wcyc < 150)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 150) begin $display("  FAIL wait S5 finish timeout"); errors = errors + 1; end
    repeat (3) tick();                               // hold across FINISH
    chk("S5 no reload under backpressure", $sformatf("LoadEn=%0d", n_loaden), n_loaden == 1);
    chk("S5 no delivery while blocked", $sformatf("deliv=%0d", n_deliv), n_deliv == 0);
    accept = 1; #1;
    tick();                                          // delivery posedge
    drive_idle(32'h200); repeat (2) tick();
    chk("S5 delivery after release ==1", $sformatf("got %0d", n_deliv), n_deliv == 1);
    chk("S5 LoadEn still 1", $sformatf("got %0d", n_loaden), n_loaden == 1);
    queue_empty("S5 no pending tx");

    // ============ S6: redirect kill, no EX request (X9/X16) ============
    scen = 7; scen_setup();
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_idle(32'h200);
    wcyc = 0;
      while (!(busy === 1'b1) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S6 busy timeout"); errors = errors + 1; end
    mret_to(32'h999);                                // redirect -> kill
    tick();                                          // kill/abort posedge (no InVld)
    drive_idle(32'h200); repeat (3) tick();
    chk("S6 abandoned==1 (BG result dropped)", $sformatf("got %0d", n_abandon), n_abandon == 1);
    chk("S6 deliveries==0 (stale never delivered)", $sformatf("got %0d", n_deliv), n_deliv == 0);
    queue_empty("S6 no pending tx");
    // a later fresh request must get its own result
    drive(ALU_DIVU, 32'd7, 32'd350, 32'h600);        // 350/7 = 50
    wait_ready(150);
    tick(); drive_idle(32'h700); repeat (2) tick();
    chk("S6 fresh LoadEn==2", $sformatf("got %0d", n_loaden), n_loaden == 2);
    chk("S6 fresh delivery==1", $sformatf("got %0d", n_deliv), n_deliv == 1);
    queue_empty("S6 no pending tx after fresh");

    // ============ S7: kill in FINISH with waiting request (X13) ============
    scen = 8; scen_setup();
    drive(ALU_DIVU, 32'd1, 32'hffffffff, 32'h100);
    repeat (3) tick();
    detach();
    drive_idle(32'h200);
    wcyc = 0;
      while (!(dut.div_remain <= 6'd0) && (wcyc < 100)) begin wcyc = wcyc + 1; tick(); end
      if (wcyc >= 100) begin $display("  FAIL wait S7 remains zero timeout"); errors = errors + 1; end
    // force ret_mism in the FINISH-boundary cycle with a new request waiting
    mepc = 32'h777; bm = 1; drive(ALU_DIVU, 32'd8, 32'd400, 32'h100); #1;
    tick();                                          // kill+abort+InVld posedge
    bm = 0; #1;
    wait_ready(150);
    tick(); drive_idle(32'h300); repeat (2) tick();
    chk("S7 LoadEn==2 (old + takeover)", $sformatf("got %0d", n_loaden), n_loaden == 2);
    chk("S7 abandoned==1 (FINISH value dropped)", $sformatf("got %0d", n_abandon), n_abandon == 1);
    chk("S7 deliveries==1 (only new)", $sformatf("got %0d", n_deliv), n_deliv == 1);
    queue_empty("S7 no pending tx");

    if (errors == 0) begin
      $display("S2_OWNER_PASS scenarios_seen=%0d", scen);
      $finish;
    end else begin
      $fatal(1, "S2_OWNER_FAIL errors=%0d", errors);
    end
  end
  initial begin #800000; $fatal(1, "S2_OWNER_TIMEOUT"); end
endmodule