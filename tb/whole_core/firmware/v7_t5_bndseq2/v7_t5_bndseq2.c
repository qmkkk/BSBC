// bndseq2: back-to-back IRQ rounds - each round: fg div -> IRQ(bg) -> ISR div check ->
// mret -> fg re-issue (consume) -> next round immediately arms again (new bg task).
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail;
volatile uint32_t g_isr_res, g_isr_ok;
extern void v7_vec(void); extern void v7_hang(void);
__asm__(
  ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_h\n.type v7_h,@function\nv7_h:\n"
  " addi sp, sp, -24\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw a0, 16(sp)\n sw a1, 20(sp)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " li a0, 100\n li a1, 7\n divu a0, a0, a1\n"
  " la t3, g_isr_res\n sw a0, 0(t3)\n"
  " li t0, 14\n bne a0, t0, 1f\n li t0, 1\n j 2f\n1:\n li t0, 0\n2:\n la t3, g_isr_ok\n sw t0, 0(t3)\n"
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw a0, 16(sp)\n lw a1, 20(sp)\n addi sp, sp, 24\n mret\n");
void v7_hang(void){ for(;;); }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_fail = 0; g_irq_cnt = 0;
  uint32_t bad = 0, nchk = 0;
  // 3 back-to-back rounds at each V
  for (uint32_t rnd = 0; rnd < 3; rnd++) {
    for (uint32_t V = 4; V <= 40; V += 4) {
      g_isr_res = 0; g_isr_ok = 0;
      uint32_t prev = g_irq_cnt;
      *TMR_REG = 0x80; *TMR_VAL = V;
      uint32_t q, rm;
      __asm__ volatile("li t4, %2\n li t5, %3\n div t6, t4, t5\n mv %0, t6\n rem t4, t4, t5\n mv %1, t4" : "=r"(q), "=r"(rm) : "i"(0x7fffffffu), "i"(1u) : "t4","t5","t6");
      uint32_t w = 0; while (g_irq_cnt == prev && w < 2000000) w++;
      if (g_irq_cnt == prev) { printf("rnd=%u V=%u NO_IRQ\n", rnd, V); g_fail++; continue; }
      nchk++;
      if (q != 0x7fffffffu || rm != 0u) { if (bad < 6) printf("rnd=%u V=%u FG q=%08x\n", rnd, V, (unsigned)q); bad++; g_fail++; }
      if (g_isr_res != 14u) { if (bad < 6) printf("rnd=%u V=%u ISR res=%08x\n", rnd, V, (unsigned)g_isr_res); bad++; g_fail++; }
    }
  }
  printf("BNDSEQ2 nchk=%u bad=%u irqs=%u fail=%u\n", (unsigned)nchk, (unsigned)bad, (unsigned)g_irq_cnt, (unsigned)g_fail);
  printf("BNDSEQ2 %s\n", g_fail ? "FAIL" : "PASS");
  return g_fail ? 1 : 0;
}
