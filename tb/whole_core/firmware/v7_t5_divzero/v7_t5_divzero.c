// divzero: div-by-zero semantics with IRQ mid-flight.
// div(x,0): q=-1 (0xffffffff), rem=x (signed div/rem: div(-1,0) q=-1 r=-1? RV spec:
// div by zero: q=-1, rem=dividend for signed; divu by zero: q=0xffffffff, rem=dividend)
// foreground divu(0x12345678, 0) -> q=0xffffffff r=0x12345678; ISR divu(100,7)=14 check.
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail;
volatile uint32_t g_isr_res;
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
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw a0, 16(sp)\n lw a1, 20(sp)\n addi sp, sp, 24\n mret\n");
void v7_hang(void){ for(;;); }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_fail = 0; g_irq_cnt = 0;
  uint32_t bad = 0;
  for (uint32_t V = 2; V <= 40; V += 2) {
    g_isr_res = 0;
    uint32_t prev = g_irq_cnt;
    *TMR_REG = 0x80; *TMR_VAL = V;
    uint32_t q, rm;
    __asm__ volatile("li t4, %2\n li t5, 0\n divu t6, t4, t5\n mv %0, t6\n remu t4, t4, t5\n mv %1, t4" : "=r"(q), "=r"(rm) : "i"(0x12345678u) : "t4","t5","t6");
    uint32_t w = 0; while (g_irq_cnt == prev && w < 2000000) w++;
    if (g_irq_cnt == prev) { printf("V=%u NO_IRQ\n", V); g_fail++; continue; }
    if (q != 0xffffffffu || rm != 0x12345678u) { if (bad < 5) printf("V=%u q=%08x rm=%08x (exp ffffffff/12345678)\n", V, (unsigned)q, (unsigned)rm); bad++; g_fail++; }
    if (g_isr_res != 14u) { if (bad < 5) printf("V=%u ISR=%08x\n", V, (unsigned)g_isr_res); bad++; g_fail++; }
  }
  printf("DIVZERO nchk=20 bad=%u irqs=%u fail=%u\n", (unsigned)bad, (unsigned)g_irq_cnt, (unsigned)g_fail);
  printf("DIVZERO %s\n", g_fail ? "FAIL" : "PASS");
  return g_fail ? 1 : 0;
}
