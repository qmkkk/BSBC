`timescale 1ns/1ps
module tb_consume2;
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
  task start_background;
    en=1;op=ALU_DIVU;a=1;b=32'hffffffff;pc=32'h100;tick();repeat(3)tick();
    bs=1;ab=1;tick();bs=0;ab=0;en=0;op=ALU_ADD;pc=32'h200;tick();
  endtask
  integer cycles;
  integer saw_consume=0, saw_ok=0;
  initial begin
    reset_dut();start_background();repeat(40)tick();
    mepc='h100;bm=1;tick();bm=0;
    // same-pc div arrives; watch cycle-by-cycle
    en=1;op=ALU_DIVU;a=1;b=32'hffffffff;pc=32'h100; // B2: equivalent consumer
    for(cycles=0;cycles<8;cycles++)begin
      #1;  // combinational sample just after posedge
      $display("T%0d result=%h ready=%0b consume=%0b active=%0b valid=%0b after=%0b loaden=%0b",
               cycles,result,ready,dut.bg_consume,dut.bg_active_q,dut.bg_valid_q,
               dut.bg_after_mret_q,dut.div_loaden);
      if(dut.bg_consume && result===32'hffffffff && ready) begin saw_consume=1; saw_ok=1; end
      tick();
    end
    // Verify the consume cycle itself delivered the retained result with
    // ready=1. The later T1+ loaden is this tb's own persistent stimulus
    // (en stays 1) re-presenting the same op after the slot was legitimately
    // consumed; in the core the EX accepts at T0 and div_valid drops with the
    // next instruction, so no reload occurs there.
    if(!saw_consume || !saw_ok)$fatal(1,"consume did not deliver retained result");
    $display("CONSUME2 PASS result=%h (delivered on consume cycle)",result);
    $finish;
  end
  initial begin #20000;$fatal(1,"timeout");end
endmodule
