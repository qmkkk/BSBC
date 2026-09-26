// probebg2: foreground div(0x80000000,3) slow (~31cy); ISR first insn is
// li t0,0 (operand_a=0 -> popcnt=0 -> OpBIsZero_SI=1) while bg DIV in flight.
// exp q=0x2AAAAAAA r=2 (0x80000000 = 2147483648 = 3*715827882 + 2)
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail;
extern void v7_vec(void); extern void v7_hang(void);
__asm__(
  ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_h\n.type v7_h,@function\nv7_h:\n"
  " addi sp, sp, -32\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw a0, 16(sp)\n sw a1, 20(sp)\n sw t4, 24(sp)\n sw t5, 28(sp)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  // operand_a=0 instruction (li -> ADDI x0,0): drives popcnt=0 -> OpBIsZero_SI=1
  " li t0, 0\n li t1, 0xffffffff\n and t2, t0, t1\n or t3, t0, t1\n xor t4, t0, t1\n"
  " li t0, 1\n li t1, 2\n add t2, t0, t1\n sub t3, t0, t1\n"
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw a0, 16(sp)\n lw a1, 20(sp)\n lw t4, 24(sp)\n lw t5, 28(sp)\n addi sp, sp, 32\n mret\n");
void v7_hang(void){ for(;;); }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_irq_cnt = 0; g_fail = 0;
  uint32_t bad = 0;
  for (uint32_t V = 2; V <= 44; V += 2) {
    uint32_t prev = g_irq_cnt;
    *TMR_REG = 0x80; *TMR_VAL = V;
    uint32_t q, rm;
    __asm__ volatile("li t4, %2\n li t5, %3\n div t6, t4, t5\n mv %0, t6\n rem t4, t4, t5\n mv %1, t4" : "=r"(q), "=r"(rm) : "i"(0x80000000u), "i"(3u) : "t4","t5","t6");
    uint32_t w = 0; while (g_irq_cnt == prev && w < 2000000) w++;
    if (g_irq_cnt == prev) { printf("V=%u NO_IRQ\n", V); g_fail++; continue; }
    if (q != 0xD5555556u || rm != 0xFFFFFFFEu) {
      if (bad < 6) printf("V=%u q=%08x rm=%08x (exp d5555556/fffffffe)\n", V, (unsigned)q, (unsigned)rm);
      bad++; g_fail++;
    }
  }
  printf("PROBEBG2 nchk=%u bad=%u irqs=%u fail=%u\n", (unsigned)(22), (unsigned)bad, (unsigned)g_irq_cnt, (unsigned)g_fail);
  printf("PROBEBG2 %s\n", g_fail ? "FAIL" : "PASS");
  return g_fail ? 1 : 0;
}

