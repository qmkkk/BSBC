// exp_matrix.c - BSBC formal core-effect matrix firmware.
// One episode = one timer-armed foreground DIV/REM followed by one machine
// timer IRQ (IRQ 7).  Episode grid: op class x ISR class x timer value V x
// deterministic round.  Results are checked against compile-time constants;
// timing is measured by mcycle inside the firmware and by the read-only
// Verilator episode monitor (TB) outside it.
//
// Op classes (one foreground operation per episode):
//   0 DIVU(0xFFFFFFFF,1)  -> 0xFFFFFFFF   (slow)
//   1 DIV (-1,1)          -> -1 = 0xFFFFFFFF (signed slow)
//   2 DIV (MIN,-1)        -> 0x80000000   (RISC-V defined overflow result)
//   3 DIVU(0x12345678,97) -> quotient     (medium)
//   4 REMU(0x12345678,97) -> remainder    (medium)
//   5 DIVU(0x12345678,0)  -> 0xFFFFFFFF   (division by zero, defined)
//   6 REMU(0x12345678,0)  -> 0x12345678   (remainder by zero, defined)
//   7 REM (-16,7)         -> -2 = 0xFFFFFFFE (signed medium)
// ISR classes: 0 = no DIV; 1 = DIVU(100,7) early (standard prologue);
//              2 = DIVU(100,7) after 16 NOPs; 3 = immediate DIV with a minimal
//              prologue (the contention/abandon regime).
// V values: 2,4,6,8,16,24,30 (timer countdown -> IRQ arrival phase grid).
#include <stdint.h>
#include <stdio.h>

#define TMR_REG (*(volatile uint32_t*)0x15000000u)
#define TMR_VAL (*(volatile uint32_t*)0x15000004u)

volatile uint32_t g_irq, g_isr_q, g_isr_class, g_trap, g_exit, g_op, g_v;
extern void exp_vec(void);
extern void exp_h(void);
extern void exp_hang(void);
extern void exp_mark(void);

__asm__(
 ".option norvc\n.section .text\n.balign 256\n.global exp_vec\nexp_vec:\n"
 "j exp_hang\nj exp_hang\nj exp_hang\nj exp_hang\nj exp_hang\nj exp_hang\nj exp_hang\nj exp_h\n"
 ".rept 24\nj exp_hang\n.endr\n"
 ".global exp_h\nexp_h:\n"
 "addi sp,sp,-40\n"
 "sw t0,0(sp)\nsw t1,4(sp)\nsw t2,8(sp)\nsw t3,12(sp)\nsw a0,16(sp)\nsw a1,20(sp)\n"
 "csrr t0,mcycle\nla t3,g_trap\nsw t0,0(t3)\n"
 "la t3,g_isr_class\nlw t2,0(t3)\n"
 "li t1,3\nbeq t2,t1,4f\n"
 "la t3,g_irq\nlw t0,0(t3)\naddi t0,t0,1\nsw t0,0(t3)\n"
 "li t1,2\nbeq t2,t1,5f\n"
 "beqz t2,3f\n"
 "j 2f\n"
 "5:\n"
 ".rept 16\nnop\n.endr\n"
 "2:\nli a0,100\nli a1,7\ndivu a0,a0,a1\nla t3,g_isr_q\nsw a0,0(t3)\n"
 "j 3f\n"
 "4:\nli a0,100\nli a1,7\ndivu a0,a0,a1\nla t3,g_isr_q\nsw a0,0(t3)\n"
 "la t3,g_irq\nlw t0,0(t3)\naddi t0,t0,1\nsw t0,0(t3)\n"
 "3:\ncsrr t0,mcycle\nla t3,g_exit\nsw t0,0(t3)\n"
 "lw t0,0(sp)\nlw t1,4(sp)\nlw t2,8(sp)\nlw t3,12(sp)\nlw a0,16(sp)\nlw a1,20(sp)\n"
 "addi sp,sp,40\nmret\n");

__attribute__((used)) void exp_hang(void){ for(;;); }
// Episode-end marker: called exactly once per episode, after the ISR returned
// and before the MEASURE print.  Its address is the TB `+done_pc` watchpoint.
__attribute__((noinline, used)) void exp_mark(void){ __asm__ volatile("" ::: "memory"); }

static inline uint32_t rdcycle(void){ uint32_t c; __asm__ volatile("csrr %0,mcycle":"=r"(c)); return c; }

#define NOPS 8
static uint32_t run_op(uint32_t op)
{
  uint32_t q = 0;
  switch (op) {
  case 0: __asm__ volatile("li t4,%1\nli t5,%2\ndivu t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0xffffffffu),"i"(1u)); break;
  case 1: __asm__ volatile("li t4,%1\nli t5,%2\ndiv t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0xffffffffu),"i"(1u)); break;
  case 2: __asm__ volatile("li t4,%1\nli t5,%2\ndiv t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0x80000000u),"i"(0xffffffffu)); break;
  case 3: __asm__ volatile("li t4,%1\nli t5,%2\ndivu t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0x12345678u),"i"(97u)); break;
  case 4: __asm__ volatile("li t4,%1\nli t5,%2\nremu t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0x12345678u),"i"(97u)); break;
  case 5: __asm__ volatile("li t4,%1\nli t5,%2\ndivu t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0x12345678u),"i"(0u)); break;
  case 6: __asm__ volatile("li t4,%1\nli t5,%2\nremu t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0x12345678u),"i"(0u)); break;
  case 7: __asm__ volatile("li t4,%1\nli t5,%2\nrem t6,t4,t5\nmv %0,t6":"=r"(q):"i"(0xfffffff0u),"i"(7u)); break;
  default: break;
  }
  return q;
}

// expected results; unsigned cases are folded by the compiler, signed cases
// are hardcoded with the arithmetic spelled out in the comments.
static const uint32_t expv[NOPS] = {
  0xffffffffu,          // 0 divu FFFFFFFF/1
  0xffffffffu,          // 1 div -1/1 = -1
  0x80000000u,          // 2 div MIN/-1 -> MIN (defined overflow)
  (0x12345678u / 97u),  // 3 divu
  (0x12345678u % 97u),  // 4 remu
  0xffffffffu,          // 5 divu by zero
  0x12345678u,          // 6 remu by zero
  0xfffffffeu,          // 7 rem -16 % 7 = -2
};

int main(void)
{
  setvbuf(stdout, 0, _IONBF, 0);
  __asm__ volatile("csrw mtvec,%0" :: "r"((uint32_t)exp_vec | 1u));
  __asm__ volatile("csrw mie,%0" :: "r"(0x80u));
  __asm__ volatile("csrsi mstatus,8");
  // set the timer IRQ mask once; per-episode we only load the countdown value.
  // (writing mask after value can lose the very first episode if the countdown
  //  expires before the mask write lands)
  TMR_REG = 0x80u;
  static const uint32_t vs[7] = {2u, 4u, 6u, 8u, 16u, 24u, 30u};
  uint32_t ncase = 0, nfail = 0;
  for (uint32_t op = 0; op < NOPS; op++)
    for (uint32_t isr = 0; isr < 4u; isr++)
      for (uint32_t vi = 0; vi < 7u; vi++)
        for (uint32_t r = 0; r < 3u; r++) {
          uint32_t V = vs[vi];
          g_op = op; g_v = V; g_isr_class = isr;
          g_irq = 0; g_isr_q = 0; g_trap = 0; g_exit = 0;
          uint32_t arm = rdcycle();
          TMR_VAL = V;                       // arm the one-shot timer
          uint32_t q = run_op(op);           // foreground DIV/REM under test
          uint32_t qok = (q == expv[op]);
          uint32_t fdone = rdcycle();
          uint32_t spin = 0;
          while (g_irq == 0 && spin < 200000u) spin++;
          exp_mark();                        // episode-end marker (TB +done_pc)
          uint32_t edone = rdcycle();
          uint32_t isrok = (isr != 0u) ? (g_isr_q == 14u) : 1u;
          uint32_t ok = qok && isrok && (g_irq == 1u);
          if (!ok) nfail++;
          ncase++;
          uint32_t lat = g_trap ? (g_trap - arm) : 0u;
          uint32_t resume = g_exit ? (fdone - g_exit) : 0u;
          printf("EXP op=%u isr=%u v=%u rd=%u q=%08x qok=%u isrok=%u irq=%u arm=%u fdone=%u edone=%u lat=%u resume=%u fail=%u\n",
                 (unsigned)op, (unsigned)isr, (unsigned)V, (unsigned)r, (unsigned)q,
                 (unsigned)qok, (unsigned)isrok, (unsigned)g_irq, (unsigned)arm,
                 (unsigned)fdone, (unsigned)edone, (unsigned)lat, (unsigned)resume, (unsigned)!ok);
        }
  printf("EXP_MATRIX %s cases=%u fails=%u\n", nfail ? "FAIL" : "PASS", (unsigned)ncase, (unsigned)nfail);
  return nfail ? 1 : 0;
}
