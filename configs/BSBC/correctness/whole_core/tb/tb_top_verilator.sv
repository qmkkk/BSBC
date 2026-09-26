// Copyright 2018 Robert Balas <balasr@student.ethz.ch>
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

// Top level wrapper for a verilator RI5CY testbench
// Contributor: Robert Balas <balasr@student.ethz.ch>

module tb_top_verilator
    #(parameter INSTR_RDATA_WIDTH = 128,
      parameter RAM_ADDR_WIDTH = 22,
      parameter BOOT_ADDR  = 'h80)
    (input logic clk_i,
     input logic  rst_ni,
     input logic  fetch_enable_i,
     output logic tests_passed_o,
     output logic tests_failed_o);

    // cycle counter
    int unsigned            cycle_cnt_q;

    // testbench result
    logic                   exit_valid;
    logic [31:0]            exit_value;


    // we either load the provided firmware or execute a small test program that
    // doesn't do more than an infinite loop with some I/O
    initial begin: load_prog
        automatic logic [1023:0] firmware;
        automatic int prog_size = 6;

        if($value$plusargs("firmware=%s", firmware)) begin
            if($test$plusargs("verbose"))
                $display("[TESTBENCH] %t: loading firmware %0s ...",
                         $time, firmware);
            $readmemh(firmware, cv32e40p_tb_wrapper_i.ram_i.dp_ram_i.mem);

        end else begin
            $display("No firmware specified");
            $finish;
        end
     end

    // abort after n cycles, if we want to
    always_ff @(posedge clk_i, negedge rst_ni) begin
        automatic int maxcycles;
        if($value$plusargs("maxcycles=%d", maxcycles)) begin
            if (~rst_ni) begin
                cycle_cnt_q <= 0;
            end else begin
                cycle_cnt_q     <= cycle_cnt_q + 1;
                if (cycle_cnt_q >= maxcycles) begin
                    // we $finish instead of $fatal because riscv-compliance
                    // interprets the return error code as total failure, which
                    // we don't want
                    $finish("Simulation aborted due to maximum cycle limit");
                end
            end
        end
    end

    // check if we succeded
    always_ff @(posedge clk_i, negedge rst_ni) begin
        if (tests_passed_o) begin
            $display("%m @ %0t: ALL TESTS PASSED", $time);
            $finish;
        end
        if (tests_failed_o) begin
            $display("%m @ %0t: TEST(S) FAILED!", $time);
            $finish;
        end
        if (exit_valid) begin
            if (exit_value == 0)
                $display("%m @ %0t: EXIT SUCCESS", $time);
            else
                $display("%m @ %0t: EXIT FAILURE: %d", exit_value, $time);
            $finish;
        end
    end

    // wrapper for cv32e40p, the memory system and stdout peripheral
    cv32e40p_tb_wrapper
        #(.INSTR_RDATA_WIDTH (INSTR_RDATA_WIDTH),
          .RAM_ADDR_WIDTH    (RAM_ADDR_WIDTH),
          .BOOT_ADDR         (BOOT_ADDR),
          .PULP_CLUSTER      (0),
          .FPU               (0),
          .PULP_ZFINX        (0),
          .DM_HALTADDRESS    (32'h1A110800)
         )
    cv32e40p_tb_wrapper_i
        (.clk_i          ( clk_i          ),
         .rst_ni         ( rst_ni         ),
         .fetch_enable_i ( fetch_enable_i ),
         .tests_passed_o ( tests_passed_o ),
         .tests_failed_o ( tests_failed_o ),
         .exit_valid_o   ( exit_valid     ),
         .exit_value_o   ( exit_value     ));


`define C cv32e40p_tb_wrapper_i.cv32e40p_core_i
`define A `C.ex_stage_i.alu_i
`define D `A.alu_div_i
longint unsigned mon_cyc=0;
integer mon_seq=0;
logic mon_active=0,mon_prev_irq=0,mon_prev_ack=0,mon_prev_arm=0;
always @(posedge clk_i) begin
 if (!rst_ni) begin mon_cyc=0;mon_active=0;mon_prev_irq=0;mon_prev_ack=0;mon_prev_arm=0;mon_seq=0;end
 else begin
  mon_cyc=mon_cyc+1;
  if(cv32e40p_tb_wrapper_i.ram_i.timer_val_valid && !mon_prev_arm && cv32e40p_tb_wrapper_i.ram_i.timer_wdata==8)begin
    mon_active=1;mon_seq=mon_seq+1;$display("TRACE ARM cyc=%0d seq=%0d",mon_cyc,mon_seq);
  end
  if(mon_active)begin
   if(cv32e40p_tb_wrapper_i.irq[7] && !mon_prev_irq)$display("TRACE IRQ cyc=%0d state=%0d remain=%0d",mon_cyc,`D.State_SP,`D.Cnt_DP);
   if(cv32e40p_tb_wrapper_i.irq_ack && !mon_prev_ack)$display("TRACE ACK cyc=%0d",mon_cyc);
   if(mon_prev_ack)$display("TRACE MEPC cyc=%0d mepc=%08x",mon_cyc,`C.mepc);
   if(`D.LoadEn_S)$display("TRACE LOAD cyc=%0d op=%0d dividend=%08x divisor=%08x rd=%0d",mon_cyc,`A.operator_i,`A.operand_b_i,`A.operand_a_i,`C.regfile_alu_waddr_ex);
   if(`D.State_SP==2)$display("TRACE FINISH cyc=%0d result=%08x",mon_cyc,`D.Res_DO);
   if(`C.regfile_alu_we_fw && `A.div_valid && `A.div_ready)$display("TRACE WRITE cyc=%0d rd=%0d value=%08x",mon_cyc,`C.regfile_alu_waddr_fw,`C.regfile_alu_wdata_fw);
   if(`C.csr_restore_mret_id)$display("TRACE MRET cyc=%0d mepc=%08x",mon_cyc,`C.mepc);
if (`A.bg_start_ok) $display("TRACE DETACH cyc=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc, `C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);
if (`A.bg_capture) $display("TRACE CAPTURE cyc=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc, `C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);
if (`A.bg_consume) $display("TRACE CONSUME cyc=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc, `C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);
if (`A.bg_abandon_now) $display("TRACE ABANDON cyc=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc, `C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);
if (`A.bg_active_q && (mon_seq==1 || mon_seq==9 || mon_seq==17)) $display("STATE cyc=%0d bg=%0d valid=%0d owner_pc=%08x divstate=%0d remain=%0d",mon_cyc,`A.bg_state_q,`A.bg_valid_q,`A.bg_pc_q,`D.State_SP,`D.Cnt_DP);

   if(`C.pc_id==32'h00000380 && `C.id_valid && `C.is_decoding)$display("TRACE ISR_ENTRY cyc=%0d",mon_cyc);
   if(`C.pc_id==32'h0000045c && `C.id_valid && `C.is_decoding)begin $display("TRACE DONE cyc=%0d",mon_cyc);mon_active=0;end
  end
  mon_prev_irq=cv32e40p_tb_wrapper_i.irq[7];mon_prev_ack=cv32e40p_tb_wrapper_i.irq_ack;
  mon_prev_arm=cv32e40p_tb_wrapper_i.ram_i.timer_val_valid;
 end
end
`undef C
`undef A
`undef D
endmodule // tb_top_verilator
