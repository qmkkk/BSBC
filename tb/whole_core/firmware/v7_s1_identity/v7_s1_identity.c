// ===========================================================================
// v7_s1_identity: whole-core S1 request-identity edge cases (architecture
// oracle: RF final value, mepc, ISR-visible state; independent of BG-slot
// internal signals).
//
// Scenarios (per run the foreground region computes a DIV at the fixed PC
// fb2_div while a very early timer IRQ detaches it):
//   run1 (E11-style by-zero, mode 0): DIVU(5, 0) detached; ISR does NOT touch
//        the operands -> equivalent re-execution -> consumes the retained
//        by-zero result.  Expect fg == 0xffffffff (by-zero q), mepc == fb2_div.
//   run2 (E12 by-zero + mismatch, mode 1): DIVU(5, 0) detached; ISR CLOBBERS
//        the divisor to 2 -> non-equivalent re-execution -> kill + real
//        reload -> fg == 5/2 == 2 (not 0xffffffff).  This distinguishes
//        "software changed the operand, recomputed a new result" from a
//        wrongly reused by-zero result.
//   run3 (E13 MIN/-1 overflow, mode 0): signed DIV(0x80000000, 0xffffffff)
//        detached; operands untouched -> equivalent consume -> fg == the
//        divider's overflow semantic value (control run provides the
//        independent reference).  mepc == fb2_div.
//   run4 (E9 redirect-back-to-owner, mode 2): DIVU(7, 3) detached; the ISR
//        EXPLICITLY rewrites mepc back to fb2_div (software redirect to the
//        owner PC) -> ret_match -> consume -> fg == 7/3 == 2.
//
// The foreground region and the ISR are assembly (the ISR can only fire
// inside the region).  minstret deltas are recorded as evidence; the hard
// assertions are the RF results and the mepc values.
// ===========================================================================
#include <stdint.h>
#include <stdio.h>

#define TMR_REG 0x15000000u
#define TMR_VAL 0x15000004u

volatile uint32_t g_fail;
volatile uint32_t g_mode;
volatile uint32_t g_isr_mepc[4];
volatile uint32_t g_irq_cnt;
volatile uint32_t g_runidx;
volatile uint32_t g_delta[4];
volatile uint32_t g_fg[4];

extern char v7_vec[];
extern void v7_hang(void);
extern char fb2_div[];
extern uint32_t fb2_region(uint32_t fg_ptr, uint32_t a, uint32_t b,
                           uint32_t is_signed, uint32_t mode);

static inline uint32_t rd_minstret(void) {
    uint32_t c;
    __asm__ volatile("csrr %0, minstret" : "=r"(c));
    return c;
}

__asm__(
    ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
    " j v7_exc\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
    " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");

// ---------------------------------------------------------------------------
// IRQ handler (mode from g_mode):
//   0 = restore operands (no change)               -> equivalent re-execution
//   1 = clobber the DIVISOR to 2                   -> non-equivalent (mismatch)
//   2 = rewrite mepc back to its original value    -> ret_match back to owner PC
// Records mepc for every IRQ.  Uses only t0/t3/t4/t5, all saved/restored.
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_h\n.type v7_h,@function\n.option norvc\n.align 2\nv7_h:\n"
    " addi sp,sp,-24\n"
    " sw t0,0(sp)\n sw t3,8(sp)\n sw t4,16(sp)\n sw t5,20(sp)\n"
    " csrr t0,mepc\n"
    " la t3,g_runidx\n lw t2,0(t3)\n slli t2,t2,2\n"
    " la t3,g_isr_mepc\n add t3,t3,t2\n sw t0,0(t3)\n"   // mepc[g_runidx] = mepc
    " la t3,g_irq_cnt\n lw t2,0(t3)\n addi t2,t2,1\n sw t2,0(t3)\n"
    " la t3,g_mode\n lw t2,0(t3)\n"          // t2 = mode (t0 keeps mepc)
    " beqz t2,4f\n"                          // mode 0: nothing
    " li t3,1\n beq t2,t3,2f\n"
    " csrw mepc,t0\n nop\n nop\n nop\n nop\n j 3f\n"   // mode 2: rewrite mepc
    "2:\n"
    " li t5,2\n nop\n nop\n nop\n j 3f\n"    // mode 1: divisor (t5) 0 -> 2
    "3:\n"
    " la t3,g_mode\n lw t2,0(t3)\n li t3,1\n beq t2,t3,5f\n"  // clobber keeps t4
    " lw t4,16(sp)\n lw t5,20(sp)\n nop\n nop\n j 6f\n"
    "5:\n nop\n nop\n nop\n nop\n j 6f\n"
    "4:\n"
    " lw t4,16(sp)\n lw t5,20(sp)\n nop\n nop\n j 6f\n"
    "6:\n"
    " lw t0,0(sp)\n lw t3,8(sp)\n addi sp,sp,24\n mret\n");

__asm__(
    ".global v7_exc\n.type v7_exc,@function\n.option norvc\n.align 2\nv7_exc:\n"
    " csrr t0,mepc\n addi t0,t0,4\n csrw mepc,t0\n mret\n");

// ---------------------------------------------------------------------------
// Foreground region: arm the timer (mode 9 -> no IRQ), compute
// op(t4, t5) at the fixed PC, store the result, disarm.
// a0=fg ptr, a1=a (dividend), a2=b (divisor), a3=is_signed, a4=mode.
// ---------------------------------------------------------------------------
__asm__(
    ".global fb2_region\n.type fb2_region,@function\n.option norvc\n.align 2\nfb2_region:\n"
    " la t3,g_mode\n sw a4,0(t3)\n"
    " li t3,0x15000000\n li t0,0x80\n sw t0,0(t3)\n"
    " li t2,6\n li t0,0x40000000\n bne a4,t0,1f\n li t2,0x40000000\n"
    "1:\n sw t2,4(t3)\n"
    " li t6,0xdeadbeef\n"
    " mv t4,a1\n mv t5,a2\n"
    ".global fb2_div\nfb2_div:\n"
    " li t0,1\n beq a3,t0,9f\n"
    " divu t6,t4,t5\n j 8f\n"
    "9:\n div t6,t4,t5\n"
    "8:\n sw t6,0(a0)\n"
    " li t3,0x15000000\n sw zero,0(t3)\n sw zero,4(t3)\n"
    " ret\n");

void v7_hang(void) {
    for (;;) {
    }
}

#define CHK(name, cond)                                                        \
    do {                                                                       \
        if (cond)                                                              \
            printf("  PASS %s\n", name);                                       \
        else {                                                                 \
            printf("  FAIL %s\n", name);                                       \
            g_fail++;                                                          \
        }                                                                      \
    } while (0)

static void run_seq(uint32_t idx, uint32_t a, uint32_t b, uint32_t is_signed,
                    uint32_t mode, uint32_t *fg) {
    uint32_t before = rd_minstret();
    g_runidx = idx;
    fb2_region((uint32_t)fg, a, b, is_signed, mode == 9u ? 0x40000000u : mode);
    g_delta[idx] = rd_minstret() - before;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    g_fail = 0;
    g_mode = 0;
    g_irq_cnt = 0;
    g_runidx = 0;

    __asm__ volatile("csrw mtvec, %0" ::"r"((uint32_t)v7_vec | 1));
    __asm__ volatile("li t0, 0x80\n csrw mie, t0" ::: "t0");
    __asm__ volatile("csrsi mstatus, 0x8");

    uint32_t fg0, fg1, fg2, fg3, fg3c;
    // run3 control (no IRQ) first: independent reference for the overflow value
    run_seq(0u, 0x80000000u, 0xffffffffu, 1u, 9u, &fg3c);   // control, no IRQ
    run_seq(0u, 5u, 0u, 0u, 0u, &fg0);        // E11: by-zero equivalent consume
    run_seq(1u, 5u, 0u, 0u, 1u, &fg1);        // E12: by-zero + divisor clobber
    run_seq(2u, 0x80000000u, 0xffffffffu, 1u, 0u, &fg2);   // E13: MIN/-1
    run_seq(3u, 7u, 3u, 0u, 2u, &fg3);        // E9: rewrite mepc back to owner PC

    CHK("A1 by-zero equivalent re-execution consumes 0xffffffff (no reload)",
        fg0 == 0xffffffffu);
    CHK("A2 by-zero + ISR-changed divisor recomputes 5/2 = 2 (not by-zero q)",
        fg1 == 2u);
    CHK("A3 MIN/-1 equivalent re-execution delivers the divider overflow value",
        fg2 == fg3c);
    CHK("A4 mepc rewritten back to the owner PC still consumes (7/3 = 2)",
        fg3 == 2u);
    // fb2_div labels the dispatch sequence; the actual DIV instructions are
    // fb2_div+8 (divu) and fb2_div+0x10 (div).  mepc must point at the DIV
    // instruction itself (precise PC).
    CHK("A5 all IRQs trapped at the DIV instruction (precise PC)",
        g_isr_mepc[0] == (uint32_t)fb2_div + 8u &&
        g_isr_mepc[1] == (uint32_t)fb2_div + 8u &&
        g_isr_mepc[2] == (uint32_t)fb2_div + 0x10u &&
        g_isr_mepc[3] == (uint32_t)fb2_div + 8u);

    printf("S1_IDENTITY fg0=%08x fg1=%08x fg2=%08x fg3=%08x fg3c=%08x\n",
           (unsigned)fg0, (unsigned)fg1, (unsigned)fg2, (unsigned)fg3,
           (unsigned)fg3c);
    printf("S1_IDENTITY mepc=%08x/%08x/%08x/%08x delta=%u/%u/%u/%u\n",
           (unsigned)g_isr_mepc[0], (unsigned)g_isr_mepc[1],
           (unsigned)g_isr_mepc[2], (unsigned)g_isr_mepc[3],
           (unsigned)g_delta[0], (unsigned)g_delta[1],
           (unsigned)g_delta[2], (unsigned)g_delta[3]);
    printf("S1_IDENTITY irq_cnt=%u\n", (unsigned)g_irq_cnt);
    printf("S1_IDENTITY %s fail=%u\n", g_fail ? "FAIL" : "PASS", (unsigned)g_fail);
    return g_fail ? 1 : 0;
}
