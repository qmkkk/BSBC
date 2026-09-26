// isrdivchk v4: REG-first arm (robust), per-round IRQ wait, ABI-correct ISR.
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail;
volatile uint32_t g_isr_div_res, g_isr_div_ok;
volatile uint32_t g_cyc_arm, g_cyc_trap;
extern void v7_vec(void); extern void v7_hang(void);
__asm__(
  ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_h\n.type v7_h,@function\nv7_h:\n"
  " addi sp, sp, -32\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw a0, 16(sp)\n sw a1, 20(sp)\n sw t4, 24(sp)\n sw t5, 28(sp)\n"
  " csrr t0, mcycle\n la t3, g_cyc_trap\n sw t0, 0(t3)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " li a0, 100\n li a1, 7\n divu a0, a0, a1\n"
  " la t3, g_isr_div_res\n sw a0, 0(t3)\n"
  " li t0, 14\n beq a0, t0, 1f\n li t0, 0\n j 2f\n1:\n li t0, 1\n2:\n la t3, g_isr_div_ok\n sw t0, 0(t3)\n"
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw a0, 16(sp)\n lw a1, 20(sp)\n lw t4, 24(sp)\n lw t5, 28(sp)\n addi sp, sp, 32\n mret\n");
void v7_hang(void){ for(;;); }
static inline uint32_t rdcycle(void){ uint32_t c; asm volatile("csrr %0, mcycle":"=r"(c)); return c; }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_fail = 0; g_irq_cnt = 0;
  uint32_t bad = 0, nchk = 0, nzero = 0, noirq = 0;
  for (uint32_t V = 2; V <= 70; V += 2) {
    g_isr_div_res = 0xDEADBEEF; g_isr_div_ok = 0;
    uint32_t prev = g_irq_cnt;
    g_cyc_arm = rdcycle();
    *TMR_REG = 0x80; *TMR_VAL = V;   // REG first (robust)
    uint32_t q;
    __asm__ volatile("li t4, %1\n li t5, 1\n div t6, t4, t5\n mv %0, t6" : "=r"(q) : "i"(0xffffffffu) : "t4","t5","t6");
    (void)q;
    uint32_t w = 0; while (g_irq_cnt == prev && w < 2000000) w++;
    nchk++;
    if (g_irq_cnt == prev) { noirq++; printf("V=%u NO_IRQ\n", V); g_fail++; continue; }
    if (g_isr_div_res == 0) nzero++;
    if (g_isr_div_res != 14) { if (bad < 6) printf("V=%u res=%08x ok=%u\n", V, (unsigned)g_isr_div_res, (unsigned)g_isr_div_ok); bad++; g_fail++; }
  }
  printf("ISRDIVCHK nchk=%u bad=%u res_zero=%u no_irq=%u irqs=%u fail=%u\n", (unsigned)nchk, (unsigned)bad, (unsigned)nzero, (unsigned)noirq, (unsigned)g_irq_cnt, (unsigned)g_fail);
  printf("ISRDIVCHK %s\n", g_fail ? "FAIL" : "PASS");
  return g_fail ? 1 : 0;
}

