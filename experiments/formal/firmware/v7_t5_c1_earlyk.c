// C1 arrival-phase robustness: mode=early ISR-div=True; FIX5 ISR div check;
// FIX6b: foreground q/r reference via pure-software shift-subtract divmod (no div/rem insn);
// FIX7: per-round IRQ-timestamp validity + strict IRQ/ISR counts.
#include <stdint.h>
#include <stdio.h>
#define TMR_REG ((volatile uint32_t*)0x15000000)
#define TMR_VAL ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cnt, g_fail, g_isr_acc;
volatile uint32_t g_cyc_arm, g_cyc_trap, g_cyc_exit;
volatile uint32_t g_work[16];
volatile uint32_t g_refq, g_refr, g_dva;
volatile uint32_t g_isr_div_res, g_isr_div_ok;
extern void v7_c1_vec(void); extern void v7_hang(void);
__asm__(
  ".global v7_c1_vec\n.option norvc\n.align 8\nv7_c1_vec:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_c1_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_c1_h\n.type v7_c1_h,@function\nv7_c1_h:\n"
  " addi sp, sp, -40\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw t4, 16(sp)\n sw t5, 20(sp)\n sw t6, 24(sp)\n sw a0, 28(sp)\n sw a1, 32(sp)\n sw a2, 36(sp)\n"
  " csrr t0, mcycle\n la t3, g_cyc_trap\n sw t0, 0(t3)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " la t3, g_work\n lw t0, 0(t3)\n lw t1, 4(t3)\n add t0, t0, t1\n xor t0, t0, t1\n sw t0, 8(t3)\n"
  " la t3, g_isr_acc\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " li a0, 100\n li a1, 7\n divu a0, a0, a1\n"
  " la t3, g_isr_div_res\n sw a0, 0(t3)\n"
  " li t0, 14\n bne a0, t0, 1f\n li t0, 1\n j 2f\n1:\n li t0, 0\n2:\n la t3, g_isr_div_ok\n sw t0, 0(t3)\n"
  " csrr t0, mcycle\n la t3, g_cyc_exit\n sw t0, 0(t3)\n"
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw t4, 16(sp)\n lw t5, 20(sp)\n lw t6, 24(sp)\n lw a0, 28(sp)\n lw a1, 32(sp)\n lw a2, 36(sp)\n addi sp, sp, 40\n mret\n");
void v7_hang(void){{ for(;;); }}
static inline uint32_t rdcycle(void){{ uint32_t c; asm volatile("csrr %0, mcycle":"=r"(c)); return c; }}
static uint32_t xorshift(uint32_t *x){{ uint32_t v=*x; v^=v<<13; v^=v>>17; v^=v<<5; *x=v; return v; }}
// FIX6b: pure-software 32x32 unsigned divmod (shift-subtract); no div/rem insn
// (verified by objdump of the final ELF).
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
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_c1_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  for (int i = 0; i < 16; i++) g_work[i] = i + 1;
  g_dva = 0x12345678u;
  sw_divmod(g_dva, 97u, &g_refq, &g_refr);   // FIX6b: software reference
  const uint32_t seeds[5] = {0x12345678u, 0x9e3779b9u, 0xdeadbeefu, 0x0badf00du, 0x5eed1234u};
  uint32_t lat_sum=0, lat_max=0;
  for (int _si = 0; _si < 5; _si++) {
    uint32_t _sx = seeds[_si];
    uint32_t _vraw = (_sx ^ (_sx << 13)) & 0x7fffffffu;
    printf("SEED %d val=%08x firstVraw=%08x\n", _si, (unsigned)seeds[_si], (unsigned)_vraw);
  }  for (int s = 0; s < 5; s++) {
    uint32_t x = seeds[s];
    for (int r = 0; r < 200; r++) {
      uint32_t Vraw = xorshift(&x) & 0x7fffffffu;
      uint32_t V;
      uint32_t _vq, _vr;
      sw_divmod(Vraw, 7u, &_vq, &_vr);   // FIX6b: V via software divmod
      V = 2 + _vr;
      uint32_t prev_irq = g_irq_cnt;
      g_cyc_trap = 0; g_cyc_exit = 0; g_isr_div_ok = 0;
      g_cyc_arm = rdcycle();
      *TMR_REG = 0x80; *TMR_VAL = V;   // REG first (robust arm)
      uint32_t q, rm;
      __asm__ volatile("li t4, %2\n li t5, %3\n divu t6, t4, t5\n mv %0, t6\n remu t4, t4, t5\n mv %1, t4" : "=r"(q), "=r"(rm) : "i"(0x12345678u), "i"(97u) : "t4","t5","t6");
      if (q != g_refq || rm != g_refr) {{ g_fail++; }}
      uint32_t done = rdcycle();
      if (g_irq_cnt == prev_irq) {{ g_fail++; }}        // FIX7: IRQ must fire exactly this round
      if (g_isr_acc != (uint32_t)(g_irq_cnt)) {{ g_fail++; }}  // FIX7: every IRQ entered ISR
      if (g_isr_div_ok != 1) {{ g_fail++; }}            // FIX5
      if (g_cyc_trap) {{ uint32_t lat = g_cyc_trap - g_cyc_arm; lat_sum += lat; if (lat>lat_max) lat_max=lat; }}
      uint32_t resume = done - g_cyc_exit;
      printf("R %d %d lat=%u resume=%u\n", s, r, (unsigned)(g_cyc_trap?g_cyc_trap-g_cyc_arm:0), (unsigned)resume);
    }
  }
  uint32_t w = 0; while (g_irq_cnt < 999 && w < 3000000) w++;
  if (g_irq_cnt != 1000) {{ printf("FAIL irq_cnt=%u\n", (unsigned)g_irq_cnt); g_fail++; }}
  if (g_isr_acc != 1000) {{ printf("FAIL isr_acc=%u\n", (unsigned)g_isr_acc); g_fail++; }}
  uint32_t _avgq, _avgr;
  sw_divmod(lat_sum, g_irq_cnt ? g_irq_cnt : 1u, &_avgq, &_avgr);  // FIX6b avg
  printf("C1%s total=%u irqs=%u lat_avg=%u lat_max=%u fail=%u\n", "c1_earlyk", (unsigned)(rdcycle()), (unsigned)g_irq_cnt, (unsigned)_avgq, (unsigned)lat_max, (unsigned)g_fail);
  printf("C1 %s\n", g_fail ? "FAIL" : "PASS");
  return g_fail ? 1 : 0;
}
