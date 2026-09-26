// R03 slot-ownership directed test:
// fg div(0x12345678,97) [slow] -> IRQ1 (bg start) -> ISR1: helper divu(100,7)
// (same-PC-as-fg helper used; must NOT consume; must compute 14) -> inner
// illegal-insn exception -> exc handler mret back to ISR (inner return,
// mepc != bg_pc: slot must stay) -> ISR mret to fg (bg_pc: slot consume ok)
// -> fg re-issue same div (consume) -> immediately IRQ2 (bg restart; slot
// must reset for the NEW request) -> ISR2 helper check -> mret -> fg re-issue.
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail, g_exc_cnt;
volatile uint32_t g_isr1_res, g_isr2_res, g_fg1_q, g_fg1_r, g_fg2_q, g_fg2_r;
extern void v7_vec(void); extern void v7_hang(void); extern void v7_exc_h(void);
__asm__(
  ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
  " j v7_exc_h\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
// v7_helper: same PC used by BOTH fg loop and ISR (100/7=14)
__asm__(
  ".global v7_helper\n.type v7_helper,@function\nv7_helper:\n"
  " li a0, 100\n li a1, 7\n divu a0, a0, a1\n ret\n");
__asm__(
  ".global v7_h\n.type v7_h,@function\nv7_h:\n"
  " addi sp, sp, -44\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw a0, 16(sp)\n sw a1, 20(sp)\n sw ra, 24(sp)\n sw t4, 28(sp)\n sw t5, 32(sp)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"" csrr t5, mepc\n sw t5, 36(sp)\n"
  // ISR1: helper div (100/7) - background busy; must compute fresh 14
  " la t0, g_isr1_res\n lw t1, 0(t0)\n jal v7_helper\n la t0, g_isr1_res\n sw a0, 0(t0)\n"
  // inner illegal insn -> exception -> handler mret back here (mepc != bg_pc)
  " .word 0xffffffff\n"
  // resume after exc: helper again (slot must still be intact)
  " jal v7_helper\n la t0, g_isr2_res\n sw a0, 0(t0)\n"
  " lw t5, 36(sp)\n csrw mepc, t5\n"" lw t5, 32(sp)\n lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw a0, 16(sp)\n lw a1, 20(sp)\n lw ra, 24(sp)\n lw t4, 28(sp)\n addi sp, sp, 44\n mret\n");
__asm__(
  ".global v7_exc_h\n.type v7_exc_h,@function\nv7_exc_h:\n"
  " addi sp, sp, -8\n sw t0, 0(sp)\n"
  " la t0, g_exc_cnt\n lw t0, 0(t0)\n addi t0, t0, 1\n la t1, g_exc_cnt\n sw t0, 0(t1)\n"
  " csrr t0, mepc\n addi t0, t0, 4\n csrw mepc, t0\n"
  " lw t0, 0(sp)\n addi sp, sp, 8\n mret\n");
void v7_hang(void){ for(;;); }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_fail=0; g_irq_cnt=0; g_exc_cnt=0;
  uint32_t bad=0;
  // round 1: fg div slow, IRQ1 mid-flight
  g_isr1_res=0; g_isr2_res=0;
  uint32_t prev=g_irq_cnt;
  *TMR_REG=0x80; *TMR_VAL=6;
  __asm__ volatile("li t4, %2\n li t5, %3\n div t6, t4, t5\n mv %0, t6\n rem t4, t4, t5\n mv %1, t4" : "=r"(g_fg1_q), "=r"(g_fg1_r) : "i"(0x12345678u), "i"(97u) : "t4","t5","t6");
  uint32_t w=0; while(g_irq_cnt==prev && w<3000000) w++;
  if(g_irq_cnt==prev){ printf("R1 NO_IRQ\n"); g_fail++; }
  if(g_isr1_res!=14){ printf("R1 ISR1 helper=%u (exp 14)\n", (unsigned)g_isr1_res); bad++; g_fail++; }
  if(g_exc_cnt==0){ printf("R1 no inner exc\n"); bad++; g_fail++; }
  if(g_isr2_res!=14){ printf("R1 ISR2-after-exc helper=%u (exp 14)\n", (unsigned)g_isr2_res); bad++; g_fail++; }
  if(g_fg1_q!=0x300b72u || g_fg1_r!=0x46u){
    printf("R1 FG q=%08x r=%08x (exp 00300b72/00000046)\n", (unsigned)g_fg1_q, (unsigned)g_fg1_r); bad++; g_fail++; }
  // round 2: immediately IRQ2 (new bg task) while fg div again
  g_isr1_res=0; g_isr2_res=0;
  prev=g_irq_cnt;
  *TMR_REG=0x80; *TMR_VAL=6;
  __asm__ volatile("li t4, %2\n li t5, %3\n div t6, t4, t5\n mv %0, t6\n rem t4, t4, t5\n mv %1, t4" : "=r"(g_fg2_q), "=r"(g_fg2_r) : "i"(0x12345678u), "i"(97u) : "t4","t5","t6");
  w=0; while(g_irq_cnt==prev && w<3000000) w++;
  if(g_irq_cnt==prev){ printf("R2 NO_IRQ\n"); g_fail++; }
  if(g_isr1_res!=14){ printf("R2 ISR helper=%u (exp 14)\n", (unsigned)g_isr1_res); bad++; g_fail++; }
  if(g_fg2_q!=0x300b72u || g_fg2_r!=0x46u){
    printf("R2 FG q=%08x r=%08x (exp 00300b72/00000046)\n", (unsigned)g_fg2_q, (unsigned)g_fg2_r); bad++; g_fail++; }
  printf("R03SLOT rounds=2 bad=%u irqs=%u exc=%u fail=%u\n", (unsigned)bad, (unsigned)g_irq_cnt, (unsigned)g_exc_cnt, (unsigned)g_fail);
  printf("R03SLOT %s\n", g_fail?"FAIL":"PASS");
  return g_fail?1:0;
}
