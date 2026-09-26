
`timescale 1ns/1ps
module tb_r03v2_v2;
  import cv32e40p_pkg::*;
  logic clk=0; always #5 clk=~clk;
  logic rst=0,en=0,ab=0,bs=0,bm=0,allow=1;
  logic [31:0] a=0,b=0,pc=0,mepc=0,result;
  logic ready,busy,cmp,te=0;
  alu_opcode_e op=ALU_ADD;
  cv32e40p_alu dut(.clk(clk),.rst_n(rst),.enable_i(en),.operator_i(op),
    .operand_a_i(a),.operand_b_i(b),.operand_c_i(32'd0),.vector_mode_i(2'b00),
    .bmask_a_i(5'd0),.bmask_b_i(5'd0),.imm_vec_ext_i(2'd0),.is_clpx_i(1'b0),
    .is_subrot_i(1'b0),.clpx_shift_i(2'd0),.result_o(result),.comparison_result_o(cmp),
    .ready_o(ready),.ex_ready_i(ready & allow),.ex_accept_i(allow & ready),.trap_enter_i(te),.abort_div_i(ab),.div_busy_o(busy),
    .pc_i(pc),.bg_start_i(bs),.bg_mret_i(bm),.mepc_i(mepc));
  task tick; @(posedge clk); #1; @(negedge clk); #1; endtask
  task reset_dut;
    rst=0;en=0;bs=0;bm=0;ab=0;allow=1;op=ALU_ADD;repeat(2)tick();rst=1;tick();
  endtask
  integer loads,cycles;
  initial begin
    // Scenario A: ISR issues same-PC div (gets LoadEn/computed) -> mret -> same-PC
    // re-issue must RECOMPUTE (not consume): reissued_q must block consume.
    reset_dut();
    // background: divu(1,0xffffffff) at pc 0x100
    en=1;op=ALU_DIVU;a=1;b=32'hffffffff;pc=32'h100;tick();repeat(3)tick();
    bs=1;ab=1;tick();bs=0;ab=0;en=0;op=ALU_ADD;pc=32'h200;tick();
    // ISR: same-PC divu(100,7) - must be accepted & computed (bg busy path)
    en=1;op=ALU_DIVU;a=7;b=100;pc=32'h100;loads=0;cycles=0;#1;
    while(!ready && cycles<80)begin if(dut.div_loaden)loads++; tick();cycles++;end
    $display("A_ISR_SAMEPC result=%h loads=%0d reissued=%0b",result,loads,dut.bg_ntrap_q);
    en=0;op=ALU_ADD;tick();
    // mret to bg_pc
    mepc=32'h100;bm=1;tick();bm=0;tick();
    // same-PC again: must NOT consume (reissued=1) -> recompute 100/7=14
    en=1;op=ALU_DIVU;a=7;b=100;pc=32'h100;loads=0;cycles=0;#1;
    while(!ready && cycles<80)begin if(dut.div_loaden)loads++; tick();cycles++;end
    $display("A_MRET_SAMEPC result=%h expected=0000000e loads=%0d reissued=%0b consume=%0b",
             result,loads,dut.bg_ntrap_q,dut.bg_consume);
    if(result!==32'd14)$fatal(1,"A: mret same-pc not recomputed");
    $finish;
  end
  initial begin #20000;$fatal(1,"timeout");end
endmodule
