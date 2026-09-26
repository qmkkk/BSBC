#!/usr/bin/env python3
"""Shared helpers for reproducing the BSBC experiments from this package.

Every path is derived from the package root (this file's grandparent), so the
package can be extracted anywhere; nothing outside the package is referenced.
The extended episode monitor below is byte-for-byte the block used by the
recorded experiments (see experiments/formal/scripts/make_exp_tb.py).
"""
from __future__ import annotations

import importlib.util
import shutil
from pathlib import Path

PKG = Path(__file__).resolve().parents[2]
FROZEN = PKG
FORMAL = PKG / 'experiments' / 'formal'
DEADLINE = PKG / 'experiments' / 'deadline'
WORK = PKG / 'build' / 'reproduction'

CONFIGS = ['B0', 'B1MIN', 'BSBC']
ASSERTIONS = {'B0': False, 'B1MIN': False, 'BSBC': True}

CONFIG_SPECIFIC = {
    'B0': [],
    'B1MIN': [
        'if (`C.div_abort) $display("TRACE ABORT cyc=%0d seq=%0d pc=%08x",mon_cyc,mon_seq,`C.pc_ex);',
    ],
    'BSBC': [
        'if (`A.bg_start_ok) $display("TRACE DETACH cyc=%0d seq=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc,mon_seq,`C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);',
        'if (`A.bg_capture) $display("TRACE CAPTURE cyc=%0d seq=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc,mon_seq,`C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);',
        'if (`A.bg_consume) $display("TRACE CONSUME cyc=%0d seq=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc,mon_seq,`C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);',
        'if (`A.bg_abandon_now) $display("TRACE ABANDON cyc=%0d seq=%0d pc=%08x result=%08x wb=%0d lsu=%0d", mon_cyc,mon_seq,`C.pc_ex, `A.result_o, `C.ex_stage_i.wb_ready_i, `C.ex_stage_i.lsu_ready_ex_i);',
    ],
}

MONITOR = '''`define C cv32e40p_tb_wrapper_i.cv32e40p_core_i
`define A `C.ex_stage_i.alu_i
`define D `A.alu_div_i
// Formal-experiment episode monitor (BSBC paper).  Read-only: it never drives
// RTL signals.  Enabled only with +mon=1 so legacy firmware runs stay quiet.
int unsigned mon_arm_val=32'hffffffff;
int unsigned mon_isr_pc=32'h00000380;
int unsigned mon_done_pc=32'h0000045c;
int          mon_en=0;
initial begin
  mon_arm_val=32'hffffffff;
  mon_isr_pc=32'h00000380;
  mon_done_pc=32'h0000045c;
  if ($test$plusargs("mon")) mon_en=1;
  $value$plusargs("arm_val=%d", mon_arm_val);
  $value$plusargs("isr_pc=%h", mon_isr_pc);
  $value$plusargs("done_pc=%h", mon_done_pc);
end
longint unsigned mon_cyc=0;
integer mon_seq=0;
logic mon_active=0,mon_prev_irq=0,mon_prev_ack=0,mon_prev_arm=0;
always @(posedge clk_i) begin
 if (!rst_ni) begin mon_cyc=0;mon_active=0;mon_prev_irq=0;mon_prev_ack=0;mon_prev_arm=0;mon_seq=0;end
 else begin
  mon_cyc=mon_cyc+1;
  if(mon_en && cv32e40p_tb_wrapper_i.ram_i.timer_val_valid && !mon_prev_arm &&
     (mon_arm_val==32'hffffffff || cv32e40p_tb_wrapper_i.ram_i.timer_wdata==mon_arm_val))begin
    mon_active=1;mon_seq=mon_seq+1;$display("TRACE ARM cyc=%0d seq=%0d",mon_cyc,mon_seq);
  end
  if(mon_active)begin
   if(cv32e40p_tb_wrapper_i.irq[7] && !mon_prev_irq)$display("TRACE IRQ cyc=%0d seq=%0d state=%0d remain=%0d",mon_cyc,mon_seq,`D.State_SP,`D.Cnt_DP);
   if(cv32e40p_tb_wrapper_i.irq_ack && !mon_prev_ack)$display("TRACE ACK cyc=%0d seq=%0d",mon_cyc,mon_seq);
   if(`D.LoadEn_S)$display("TRACE LOAD cyc=%0d seq=%0d op=%0d dividend=%08x divisor=%08x rd=%0d",mon_cyc,mon_seq,`A.operator_i,`A.operand_b_i,`A.operand_a_i,`C.regfile_alu_waddr_ex);
   if(`D.State_SP==2)$display("TRACE FINISH cyc=%0d seq=%0d result=%08x",mon_cyc,mon_seq,`D.Res_DO);
   if(`C.regfile_alu_we_fw && `A.div_valid && `A.div_ready)$display("TRACE WRITE cyc=%0d seq=%0d rd=%0d value=%08x",mon_cyc,mon_seq,`C.regfile_alu_waddr_fw,`C.regfile_alu_wdata_fw);
   if(`C.csr_restore_mret_id)$display("TRACE MRET cyc=%0d seq=%0d mepc=%08x",mon_cyc,mon_seq,`C.mepc);
   if(`C.pc_id==mon_isr_pc && `C.id_valid && `C.is_decoding)$display("TRACE ISR_ENTRY cyc=%0d seq=%0d mepc=%08x",mon_cyc,mon_seq,`C.mepc);
   if(`C.pc_id==mon_done_pc && `C.id_valid && `C.is_decoding)begin $display("TRACE DONE cyc=%0d seq=%0d",mon_cyc,mon_seq);mon_active=0;end
   // --- config-specific event lines ---
@CONFIG_LINES@
  end
  mon_prev_irq=cv32e40p_tb_wrapper_i.irq[7];mon_prev_ack=cv32e40p_tb_wrapper_i.irq_ack;
  mon_prev_arm=cv32e40p_tb_wrapper_i.ram_i.timer_val_valid;
 end
end
`undef C
`undef A
`undef D
endmodule // tb_top_verilator
'''


def extend_tb(cfg: str) -> str:
    """Return the frozen TB with the recorded read-only episode monitor."""
    tb = (FROZEN / 'configs' / cfg / 'correctness' / 'whole_core' / 'tb' / 'tb_top_verilator.sv').read_text()
    marker = '`define C cv32e40p_tb_wrapper_i.cv32e40p_core_i'
    prefix = tb[:tb.index(marker)]
    block = MONITOR.replace('@CONFIG_LINES@', '\n'.join('   ' + ln for ln in CONFIG_SPECIFIC[cfg]))
    return prefix + block


def prepare_work() -> None:
    """Copy the three frozen configs into reproduce/work with the extended TB
    and stage every shipped firmware HEX (no RISC-V toolchain needed)."""
    for cfg in CONFIGS:
        dst = WORK / 'configs' / cfg
        if dst.exists():
            shutil.rmtree(dst)
        shutil.copytree(FROZEN / 'configs' / cfg, dst)
        tb = dst / 'correctness' / 'whole_core' / 'tb' / 'tb_top_verilator.sv'
        with tb.open('w', newline='\n') as f:
            f.write(extend_tb(cfg))
        fw_dst = dst / 'firmware'
        for src_dir in (FORMAL / 'firmware', DEADLINE / 'firmware'):
            for hexf in sorted(src_dir.glob('*.hex')):
                shutil.copy(hexf, fw_dst / hexf.name)


def load_runner():
    spec = importlib.util.spec_from_file_location(
        'strict_runner', PKG / 'scripts' / 'correctness' / 'run_whole_core.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def nm_syms(path: Path) -> dict:
    out = {}
    for ln in Path(path).read_text().splitlines():
        parts = ln.split()
        if len(parts) == 3:
            out[parts[2]] = int(parts[0], 16)
    return out
