// R03 slot v3: inner exception BEFORE helper. fg div slow -> IRQ1 -> ISR:
// illegal insn -> exc handler (mepc+4, mret back to ISR) -> helper(100/7)
// -> mret to fg -> fg re-issue (consume). Then IRQ2 same pattern.
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail, g_exc_cnt;
volatile uint32_t g_isr_res, g_fg_q, g_fg_r;
extern void v7_vec(void); extern void v7_hang(void); extern void v7_exc_h(void);
__asm__(
  ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
  " j v7_exc_h\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_helper\n.type v7_helper,@function\nv7_helper:\n"
  " li a0, 100\n li a1, 7\n divu a0, a0, a1\n ret\n");
__asm__(
  ".global v7_h\n.type v7_h,@function\nv7_h:\n"
  " addi sp, sp, -36\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw a0, 16(sp)\n sw ra, 20(sp)\n sw t4, 24(sp)\n sw t5, 28(sp)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"" csrr t4, mepc\n sw t4, 32(sp)\n"
  " .word 0xffffffff\n"
  " jal v7_helper\n la t3, g_isr_res\n sw a0, 0(t3)\n"
  " lw t4, 32(sp)\n csrw mepc, t4\n"" lw t5, 28(sp)\n lw t4, 24(sp)\n lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw a0, 16(sp)\n lw ra, 20(sp)\n addi sp, sp, 36\n mret\n");
__asm__(
  ".global v7_exc_h\n.type v7_exc_h,@function\nv7_exc_h:\n"
  " addi sp, sp, -8\n sw t0, 0(sp)\n"
  " la t0, g_exc_cnt\n lw t0, 0(t0)\n addi t0, t0, 1\n la t1, g_exc_cnt\n sw t0, 0(t1)\n"
  " csrr t0, mepc\n addi t0, t0, 4\n csrw mepc, t0\n"
  " lw t0, 0(sp)\n addi sp, sp, 8\n mret\n");
void v7_hang(void){ for(;;); }
static void fg_div(void){
  __asm__ volatile("li t4, %2\n li t5, %3\n div t6, t4, t5\n mv %0, t6\n rem t4, t4, t5\n mv %1, t4" : "=r"(g_fg_q), "=r"(g_fg_r) : "i"(0x12345678u), "i"(97u) : "t4","t5","t6");
}
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_fail=0; g_irq_cnt=0; g_exc_cnt=0;
  uint32_t bad=0;
  for(int rnd=1; rnd<=2; rnd++){
    g_isr_res=0;
    uint32_t prev=g_irq_cnt;
    *TMR_REG=0x80; *TMR_VAL=6;
    fg_div();
    uint32_t w=0; while(g_irq_cnt==prev && w<3000000) w++;
    if(g_irq_cnt==prev){ printf("R%d NO_IRQ\n", rnd); g_fail++; continue; }
    if(g_isr_res!=14){ printf("R%d ISR helper=%u (exp 14)\n", rnd, (unsigned)g_isr_res); bad++; g_fail++; }
    if(g_fg_q!=0x300b72u || g_fg_r!=0x46u){
      printf("R%d FG q=%08x r=%08x (exp 00300b72/00000046)\n", rnd, (unsigned)g_fg_q, (unsigned)g_fg_r); bad++; g_fail++; }
  }
  printf("R03C rounds=2 bad=%u irqs=%u exc=%u fail=%u\n", (unsigned)bad, (unsigned)g_irq_cnt, (unsigned)g_exc_cnt, (unsigned)g_fail);
  printf("R03C %s\n", g_fail?"FAIL":"PASS");
  return g_fail?1:0;
}
