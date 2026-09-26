// dl_periodic_v2.c - sweep-2: fixed countdown OFF=16 from timer programming,
// periods {144,176,208,256} (see PLAN_ADDENDUM_SWEEP2.md); absolute releases and
// per-job deadline semantics unchanged from sweep-1.
//
// Predeclared parameters (see PLAN.md, fixed before any run):
//   DL_T   : period in cycles (48/64/80/96); deadline D = T (implicit)
//   DL_SCEN: 0 = ISR without DIV, 1 = ISR with DIVU(100,7) (early)
//   N = 200 jobs, IRQ target offset OFF = 8 cycles after each absolute release.
//
// Absolute schedule: R_n = R0 + n*T from mcycle.  The single-shot TB timer is
// re-armed each period with delay = (R_n + OFF) - now (clamped to >= 1), so a
// late job does NOT shift later releases; it only makes rel_obs > R_n, which is
// recorded.  Per-job data is buffered and printed after the loop, so the UART
// never distorts the timed schedule.
#include <stdint.h>
#include <stdio.h>

#ifndef DL_T
#define DL_T 64
#endif
#ifndef DL_SCEN
#define DL_SCEN 0
#endif
#define DL_N 200u
#define DL_OFF 16u

#define TMR_REG (*(volatile uint32_t*)0x15000000u)
#define TMR_VAL (*(volatile uint32_t*)0x15000004u)

volatile uint32_t g_irq, g_isr_q, g_scen, g_trap, g_exit;
extern void dl_vec(void);
extern void dl_h(void);
extern void dl_hang(void);
extern void dl_mark(void);

__asm__(
 ".option norvc\n.section .text\n.balign 256\n.global dl_vec\ndl_vec:\n"
 "j dl_hang\nj dl_hang\nj dl_hang\nj dl_hang\nj dl_hang\nj dl_hang\nj dl_hang\nj dl_h\n"
 ".rept 24\nj dl_hang\n.endr\n"
 ".global dl_h\ndl_h:\n"
 "addi sp,sp,-40\n"
 "sw t0,0(sp)\nsw t1,4(sp)\nsw t2,8(sp)\nsw t3,12(sp)\nsw a0,16(sp)\nsw a1,20(sp)\n"
 "csrr t0,mcycle\nla t3,g_trap\nsw t0,0(t3)\n"
 "la t3,g_scen\nlw t2,0(t3)\n"
 "beqz t2,2f\n"
 "li a0,100\nli a1,7\ndivu a0,a0,a1\nla t3,g_isr_q\nsw a0,0(t3)\n"
 "2:\ncsrr t0,mcycle\nla t3,g_exit\nsw t0,0(t3)\n"
 "la t3,g_irq\nlw t0,0(t3)\naddi t0,t0,1\nsw t0,0(t3)\n"
 "lw t0,0(sp)\nlw t1,4(sp)\nlw t2,8(sp)\nlw t3,12(sp)\nlw a0,16(sp)\nlw a1,20(sp)\n"
 "addi sp,sp,40\nmret\n");

__attribute__((used)) void dl_hang(void) { for (;;); }
// One call per job: the TB +done_pc watchpoint closes the monitor segment.
__attribute__((noinline, used)) void dl_mark(void) { __asm__ volatile("" ::: "memory"); }

static inline uint32_t rdcycle(void) { uint32_t c; __asm__ volatile("csrr %0,mcycle" : "=r"(c)); return c; }

static const uint32_t EXP_Q = 0x12345678u / 97u;
static const uint32_t EXP_R = 0x12345678u % 97u;

static volatile uint32_t j_rel[DL_N], j_relobs[DL_N], j_tw[DL_N], j_comp[DL_N], j_over[DL_N],
                         j_miss[DL_N], j_coll[DL_N], j_q[DL_N], j_r[DL_N];

int main(void)
{
  setvbuf(stdout, 0, _IONBF, 0);
  __asm__ volatile("csrw mtvec,%0" :: "r"((uint32_t)dl_vec | 1u));
  __asm__ volatile("csrw mie,%0" :: "r"(0x80u));
  __asm__ volatile("csrsi mstatus,8");
  g_scen = DL_SCEN;
  TMR_REG = 0x80u;                       // IRQ mask, set once

  const uint32_t T = DL_T, D = DL_T, OFF = DL_OFF, N = DL_N;
  uint32_t R0 = rdcycle() + 64u;
  uint32_t acc = 0x12345678u;
  uint32_t miss_count = 0, coll_count = 0, qfails = 0, isrfails = 0;

  for (uint32_t n = 0; n < N; n++) {
    uint32_t rel = R0 + n * T;           // absolute release, independent of history
    while (rdcycle() < rel) { }          // wait for release (late -> immediate)
    uint32_t rel_obs = rdcycle();
    uint32_t tw = rdcycle();
    TMR_VAL = DL_OFF;                    // fixed countdown from programming (sweep-2)
    uint32_t irq_before = g_irq;

    uint32_t q = 0, r = 0;               // job body
    __asm__ volatile("li t4,%1\nli t5,%2\ndivu t6,t4,t5\nmv %0,t6" : "=r"(q) : "i"(0x12345678u), "i"(97u) : "t4", "t5", "t6");
    __asm__ volatile("li t4,%1\nli t5,%2\nremu t6,t4,t5\nmv %0,t6" : "=r"(r) : "i"(0x12345678u), "i"(97u) : "t4", "t5", "t6");
    uint32_t qok = (q == EXP_Q) && (r == EXP_R);
    acc = acc * 31u + (q ^ r);
    uint32_t comp = rdcycle();
    uint32_t irq_after = g_irq;
    uint32_t dl = rel + D;
    uint32_t over = (comp > dl) ? (comp - dl) : 0u;
    uint32_t miss = (comp > dl) ? 1u : 0u;
    uint32_t coll = (irq_after > irq_before) ? 1u : 0u;

    miss_count += miss; coll_count += coll; qfails += qok ? 0u : 1u;
    if (DL_SCEN && (g_isr_q != 14u)) isrfails++;
    j_rel[n] = rel; j_relobs[n] = rel_obs; j_tw[n] = tw; j_comp[n] = comp; j_over[n] = over;
    j_miss[n] = miss; j_coll[n] = coll; j_q[n] = q; j_r[n] = r;
    dl_mark();
  }

  for (uint32_t n = 0; n < N; n++)
    printf("JOB n=%u rel=%u relobs=%u tw=%u dl=%u comp=%u resp=%u over=%u miss=%u coll=%u q=%08x r=%08x\n",
           (unsigned)n, (unsigned)j_rel[n], (unsigned)j_relobs[n], (unsigned)j_tw[n],
           (unsigned)(j_rel[n] + T), (unsigned)j_comp[n], (unsigned)(j_comp[n] - j_relobs[n]),
           (unsigned)j_over[n], (unsigned)j_miss[n], (unsigned)j_coll[n], (unsigned)j_q[n],
           (unsigned)j_r[n]);

  printf("DL_SUMMARY T=%u scen=%u N=%u miss=%u coll=%u qfails=%u isrfails=%u irqs=%u acc=%08x\n",
         (unsigned)DL_T, (unsigned)DL_SCEN, (unsigned)N, (unsigned)miss_count,
         (unsigned)coll_count, (unsigned)qfails, (unsigned)isrfails, (unsigned)g_irq,
         (unsigned)acc);
  uint32_t ok = (qfails == 0u) && (isrfails == 0u) && (g_irq == N);
  printf("DL %s\n", ok ? "PASS" : "FAIL");
  return ok ? 0 : 1;
}
