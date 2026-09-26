// P2/P3/P4 unified workload: FIX6 software-divisor reference (no div/rem insn),
// FIX7 per-round timestamp validity + strict counts. ISR keeps original shape
// (no ISR div); foreground divu/remu compared against pure-software ref.
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail, g_isr_acc;
volatile uint32_t g_cyc_arm, g_cyc_trap, g_cyc_first_work;
volatile uint32_t g_work[16];
volatile uint32_t g_dva = 0x12345678u;
volatile uint32_t g_refq = 0;
volatile uint32_t g_refr = 0;
extern void v7_p234_vec(void); extern void v7_hang(void);
__asm__(
  ".global v7_p234_vec\n.option norvc\n.align 8\nv7_p234_vec:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_p234_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_p234_h\n.type v7_p234_h,@function\nv7_p234_h:\n"
  " addi sp, sp, -32\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw t4, 16(sp)\n sw t5, 20(sp)\n sw t6, 24(sp)\n sw a0, 28(sp)\n"
  " csrr t0, mcycle\n la t3, g_cyc_trap\n sw t0, 0(t3)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " la t3, g_work\n lw t0, 0(t3)\n lw t1, 4(t3)\n add t0, t0, t1\n xor t0, t0, t1\n sw t0, 8(t3)\n"
  " csrr t0, mcycle\n la t3, g_cyc_first_work\n sw t0, 0(t3)\n"
  " la t3, g_isr_acc\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw t4, 16(sp)\n lw t5, 20(sp)\n lw t6, 24(sp)\n lw a0, 28(sp)\n addi sp, sp, 32\n mret\n");
void v7_hang(void){ for(;;); }
static inline uint32_t rdcycle(void){ uint32_t c; asm volatile("csrr %0, mcycle":"=r"(c)); return c; }
// FIX6: pure-software 32x32 unsigned divide/remainder (shift-subtract).
// No div/rem instructions: verified by objdump of the final ELF.
static void sw_divmod(uint32_t a, uint32_t b, volatile uint32_t *q, volatile uint32_t *r){
  uint32_t qq = 0, rr = 0;
  if (b == 0) { *q = 0xffffffffu; *r = a; return; }
  for (int i = 31; i >= 0; i--) {
    rr = (rr << 1) | ((a >> i) & 1u);
    if (rr >= b) { rr -= b; qq |= (1u << i); }
  }
  *q = qq; *r = rr;
}
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_p234_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_fail = 0; g_irq_cnt = 0; g_isr_acc = 0;
  for (int i = 0; i < 8; i++) g_work[i] = i + 1;
  const uint32_t P = 25;
  const uint32_t DVB = 97u;
  // FIX6: reference computed by shift-subtract software routine, NOT div/rem insn
  sw_divmod(g_dva, DVB, &g_refq, &g_refr);
  uint32_t acc = 0;
  uint32_t t0_all = rdcycle();
  uint32_t lat_sum = 0, lat_max = 0;
  for (int r = 0; r < 200; r++) {
    uint32_t prev_irq = g_irq_cnt;
    g_cyc_trap = 0; g_cyc_first_work = 0;
    g_cyc_arm = rdcycle();
    *TMR_REG = 0x80; *TMR_VAL = P;   // REG first
    uint32_t q, rm;
    __asm__ volatile("li t4, %2\n li t5, %3\n divu t6, t4, t5\n mv %0, t6\n remu t4, t4, t5\n mv %1, t4" : "=r"(q), "=r"(rm) : "i"(0x12345678u), "i"(97u) : "t4","t5","t6");
    if (q != g_refq) { printf("FAIL q r=%d got=%08x exp=%08x\n", r, (unsigned)q, (unsigned)g_refq); g_fail++; }
    if (rm != g_refr) { printf("FAIL r r=%d got=%08x exp=%08x\n", r, (unsigned)rm, (unsigned)g_refr); g_fail++; }
    acc = acc * 31u + (q ^ rm) + g_work[r & 7];
    // FIX7: per-round timestamp validity - this round's IRQ must have fired
    if (g_irq_cnt == prev_irq) { printf("FAIL ts r=%d\n", r); g_fail++; }
    if (g_cyc_trap) { uint32_t lat = g_cyc_trap - g_cyc_arm; lat_sum += lat; if (lat > lat_max) lat_max = lat; }
  }
  uint32_t total = rdcycle() - t0_all;
  uint32_t w = 0; while (g_irq_cnt < 199 && w < 2000000) w++;
  if (g_irq_cnt != 200) { printf("FAIL irqs=%u\n", (unsigned)g_irq_cnt); g_fail++; }
  if (g_isr_acc != 200) { printf("FAIL isr_acc=%u\n", (unsigned)g_isr_acc); g_fail++; }
  uint32_t _avgq, _avgr;
  sw_divmod(lat_sum, g_irq_cnt ? g_irq_cnt : 1u, &_avgq, &_avgr);  // FIX6b avg
  printf("P234 total_cyc=%u irqs=%u lat_avg=%u lat_max=%u fail=%u\n", (unsigned)total, (unsigned)g_irq_cnt, (unsigned)_avgq, (unsigned)lat_max, (unsigned)g_fail);
  printf("P234 %s\n", g_fail ? "FAIL" : "PASS");
  return g_fail ? 1 : 0;
}
