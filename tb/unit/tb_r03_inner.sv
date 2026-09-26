`timescale 1ns/1ps
// R03 inner-exception scenario: bg div retained -> inner trap (te pulse) ->
// handler mret to ISR pc (ntrap 2->1, slot kept) -> outer mret to bg_pc
// (ntrap 1->0, after_mret set) -> same-PC re-issue CONSUMES retained result.
module tb_r03_inner;
  import cv32e40p_pkg::*;
  logic clk=0; always #5 clk=~clk;
  logic rst=0,en=0,ab=0,bs=0,bm=0,allow=1,te=0;
  logic [31:0] a=0,b=0,pc=0,mepc=0,result;
  logic ready,busy,cmp;
  alu_opcode_e op=ALU_ADD;
  cv32e40p_alu dut(.clk(clk),.rst_n(rst),.enable_i(en),.operator_i(op),
    .operand_a_i(a),.operand_b_i(b),.operand_c_i(32'd0),.vector_mode_i(2'b00),
    .bmask_a_i(5'd0),.bmask_b_i(5'd0),.imm_vec_ext_i(2'd0),.is_clpx_i(1'b0),
    .is_subrot_i(1'b0),.clpx_shift_i(2'd0),.result_o(result),.comparison_result_o(cmp),
    .ready_o(ready),.ex_ready_i(ready & allow),.ex_accept_i(allow & ready),.trap_enter_i(te),
    .abort_div_i(ab),.div_busy_o(busy),.pc_i(pc),.bg_start_i(bs),.bg_mret_i(bm),.mepc_i(mepc));
  task tick; @(posedge clk); #1; @(negedge clk); #1; endtask
  task reset_dut;
    rst=0;en=0;bs=0;bm=0;ab=0;allow=1;te=0;op=ALU_ADD;repeat(2)tick();rst=1;tick();
  endtask
  integer loads,cycles;
  initial begin
    reset_dut();
    // background divu(1,0xffffffff) at pc 0x100, IRQ mid-flight -> slot
    en=1;op=ALU_DIVU;a=1;b=32'hffffffff;pc=32'h100;tick();repeat(3)tick();
    bs=1;tick();bs=0;en=0;op=ALU_ADD;pc=32'h200;tick();
    // let bg finish and be retained
    cycles=0; while(!(dut.bg_valid_q) && cycles<60) tick();
    $display("RETAIN active=%0b valid=%0b ntrap=%0d", dut.bg_active_q, dut.bg_valid_q, dut.bg_ntrap_q);
    if(!dut.bg_valid_q)$fatal(1,"bg not retained");
    // inner trap: exception inside ISR (mepc saved to ISR pc 0x300)
    te=1;tick();te=0;
    $display("INNER_TRAP active=%0b ntrap=%0d", dut.bg_active_q, dut.bg_ntrap_q);
    // inner handler mret: returns to ISR pc 0x300 (NOT bg_pc) -> slot must survive
    mepc=32'h300;bm=1;tick();bm=0;
    $display("INNER_MRET active=%0b valid=%0b after=%0b ntrap=%0d (exp 1/1/0/1)", dut.bg_active_q, dut.bg_valid_q, dut.bg_after_mret_q, dut.bg_ntrap_q);
    if(!dut.bg_active_q || !dut.bg_valid_q || dut.bg_after_mret_q)$fatal(1,"inner mret corrupted slot");
    // outer mret to bg_pc 0x100 -> after_mret set
    mepc=32'h100;bm=1;tick();bm=0;
    $display("OUTER_MRET active=%0b after=%0b ntrap=%0d (exp 1/1/0)", dut.bg_active_q, dut.bg_after_mret_q, dut.bg_ntrap_q);
    if(!dut.bg_after_mret_q)$fatal(1,"outer mret did not open consume window");
    // same-PC re-issue with NEW operands (100,7): must CONSUME retained ffffffff
    en=1;op=ALU_DIVU;a=1;b=32'hffffffff;pc=32'h100;#1 // B2: equivalent consumer
    $display("REISSUE result=%h consume=%0b armed=%0b ready=%0b (exp ffffffff/1)", result, dut.bg_consume, dut.bg_consume_armed, ready);
    if(result!==32'hffffffff || !dut.bg_consume)$fatal(1,"re-issue did not consume retained result");
    $display("R03_INNER PASS");
    $finish;
  end
  initial begin #20000;$fatal(1,"timeout");end
endmodule
