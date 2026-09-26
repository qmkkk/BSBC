// ===========================================================================
// v7_golden_v3.c  --  Golden Correctness Spec v3 whole-core directed checks
// ===========================================================================
// Implementation-correctness micro-test (NOT a paper experiment).  Checks the
// two issues that the v3 double review found on top of R12-residual:
//
//   F) minstret across an IRQ-offset sweep that contains the LoadEn window.
//      The same deterministic region is measured for many timer offsets; the
//      delta over the region must not depend on the offset.  A same-cycle
//      issue+detach must cancel (hold), a previously counted detach must be
//      removed (-1), and the re-executed DIV must add exactly one execution.
//   G) mcountinhibit.IR = 1: a detaching run must not move minstret at all
//      (no increment and no detach correction).
//   H) minstret = 0 + inhibited + detach: must stay 0 (no underflow).
//   I) consume-window redirect: after the outer mret opened the consume window,
//      a new trap whose handler returns to a DIFFERENT PC must invalidate the
//      episode; a later execution of the SAME static DIV (same PC) must
//      recompute its own result instead of consuming the stale payload.
//
// Timer peripheral (mm_ram.sv): 0x1500_0000 = IRQ mask, 0x1500_0004 = delay.
// IRQ line 7 -> mcause 0x80000007.
// ===========================================================================
#include <stdint.h>
#include <stdio.h>

#define TMR_REG ((volatile uint32_t *)0x15000000)
#define TMR_VAL ((volatile uint32_t *)0x15000004)

#define SWEEP_MIN 1u
#define SWEEP_MAX 40u
#define SWEEP_N   (SWEEP_MAX - SWEEP_MIN + 1u)

volatile uint32_t g_fail;
volatile uint32_t g_irq_cnt;
volatile uint32_t g_isr_div, g_isr_mepc, g_isr_mcause;
volatile uint32_t g_last_delta;
volatile uint32_t g_redirect_mode;   // ISR rewrites mepc when set
volatile uint32_t g_redir_target;    // redirect target address
volatile uint32_t g_v2_arm;          // timer delay armed by the first ISR (0 = off)
volatile uint32_t g_isr_mepc_log[4]; // per-IRQ mepc history
volatile uint32_t g_deltas[SWEEP_N];
volatile uint32_t g_detach_mask[SWEEP_N];

extern char v7_vec[];
extern void v7_hang(void);
extern char fgdiv[];
extern char redir_div[];
extern char redir_after[];
extern uint32_t fg_run(uint32_t v);               // -> div result, sets g_last_delta
extern uint32_t rdiv_run(uint32_t a, uint32_t b, uint32_t v);

static inline uint32_t rd_minstret(void) {
    uint32_t c;
    __asm__ volatile("csrr %0, minstret" : "=r"(c));
    return c;
}

static inline void wr_mcountinhibit(uint32_t v) {
    __asm__ volatile("csrw mcountinhibit, %0" ::"r"(v));
}

static inline void wr_minstret(uint32_t v) {
    __asm__ volatile("csrw minstret, %0" ::"r"(v));
}

__asm__(
    ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
    " j v7_exc\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
    " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");

// ---------------------------------------------------------------------------
// timer IRQ handler.  Records mepc/mcause per IRQ index, optionally arms the
// timer for a second IRQ (IRQ #1 only), optionally redirects the return
// address (IRQ #2 only), then runs its own DIV (1000/3 = 333) and preserves
// the interrupted DIV operands t4/t5 (B2 equivalence contract).
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_h\n.type v7_h,@function\n.option norvc\n.align 2\nv7_h:\n"
    " addi sp,sp,-40\n"
    " sw t0,0(sp)\n sw t1,4(sp)\n sw t2,8(sp)\n sw t3,12(sp)\n sw a0,16(sp)\n sw a1,20(sp)\n"
    " sw t4,24(sp)\n sw t5,28(sp)\n"   // B2: preserve the interrupted DIV operands
    " la t3,g_irq_cnt\n lw t1,0(t3)\n"                    // t1 = IRQ index (0-based)
    " csrr t0,mepc\n"
    " la t3,g_isr_mepc\n sw t0,0(t3)\n"
    " la t2,g_isr_mepc_log\n andi t3,t1,3\n slli t3,t3,2\n add t2,t2,t3\n sw t0,0(t2)\n"
    " csrr t0,mcause\n la t3,g_isr_mcause\n sw t0,0(t3)\n"
    " addi t1,t1,1\n la t3,g_irq_cnt\n sw t1,0(t3)\n"
    " la t3,g_v2_arm\n lw t2,0(t3)\n beqz t2,2f\n"        // arm IRQ#2?
    " li t3,1\n bne t1,t3,2f\n"                           // only after IRQ #1
    " la t3,0x15000000\n li t0,0x80\n sw t0,0(t3)\n sw t2,4(t3)\n"
    "2:\n"
    " la t3,g_redirect_mode\n lw t0,0(t3)\n beqz t0,3f\n"
    " li t3,2\n bne t1,t3,3f\n"                           // only on IRQ #2
    " la t3,g_redir_target\n lw t0,0(t3)\n csrw mepc,t0\n"
    "3:\n"
    " li t4,1000\n li t5,3\n divu a0,t4,t5\n"
    " la t3,g_isr_div\n sw a0,0(t3)\n"
    " lw t0,0(sp)\n lw t1,4(sp)\n lw t2,8(sp)\n lw t3,12(sp)\n lw a0,16(sp)\n lw a1,20(sp)\n"
    " lw t4,24(sp)\n lw t5,28(sp)\n"
    " addi sp,sp,40\n mret\n");

// ---------------------------------------------------------------------------
// synchronous exception handler (illegal instruction) - not used by the v3
// checks but kept so the vector table is complete (mirrors R12-residual).
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_exc\n.type v7_exc,@function\n.option norvc\n.align 2\nv7_exc:\n"
    " csrr t0,mepc\n addi t0,t0,4\n csrw mepc,t0\n mret\n");

// ---------------------------------------------------------------------------
// case F: identical instruction stream for every timer offset.  Measures the
// minstret delta over the region and returns the DIV result.
// ---------------------------------------------------------------------------
__asm__(
    ".global fg_run\n.type fg_run,@function\n.option norvc\n.align 2\n"
    "fg_run:\n"
    " mv a4, a0\n"
    " csrr a6, minstret\n"                 // ---- region start
    " la t0, 0x15000000\n"
    " li t1, 0x80\n sw t1, 0(t0)\n"        // timer irq mask = 0x80 (line 7)
    " sw a4, 4(t0)\n"                      // timer value = V
    " li t4, 100\n li t5, 7\n"
    ".global fgdiv\nfgdiv:\n"
    " div t6, t4, t5\n"                    // <- interrupted instruction
    " mv a7, t6\n"
    " li a5, 200\n"
    "1:\n addi a5, a5, -1\n bnez a5, 1b\n" // fixed deterministic delay
    " csrr a1, minstret\n"                 // ---- region end
    " sub a1, a1, a6\n"
    " la t0, g_last_delta\n sw a1, 0(t0)\n"
    " mv a0, a7\n"
    " ret\n");

// ---------------------------------------------------------------------------
// case I: DIV at a fixed PC, timer armed inside the function.  a0/a1 are the
// operands, a2 is the timer value.  The ISR may redirect the return address.
// ---------------------------------------------------------------------------
__asm__(
    ".global rdiv_run\n.type rdiv_run,@function\n.option norvc\n.align 2\n"
    "rdiv_run:\n"
    " la t0, 0x15000000\n"
    " li t1, 0x80\n sw t1, 0(t0)\n"
    " sw a2, 4(t0)\n"
    " mv t4, a0\n mv t5, a1\n"
    ".global redir_div\nredir_div:\n"
    " divu t6, t4, t5\n"
    ".global redir_after\nredir_after:\n"
    " mv a0, t6\n"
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

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    g_fail = 0;
    g_irq_cnt = 0;
    g_isr_div = 0;
    g_isr_mepc = 0;
    g_isr_mcause = 0;
    g_redirect_mode = 0;
    g_redir_target = 0;

    __asm__ volatile("csrw mtvec, %0" ::"r"((uint32_t)v7_vec | 1));
    __asm__ volatile("li t0, 0x80\n csrw mie, t0" ::: "t0");
    __asm__ volatile("csrsi mstatus, 0x8");

    (void)rd_minstret();

    // ---------------- F: minstret offset sweep (incl. LoadEn window) -------
    uint32_t prev = g_irq_cnt;
    (void)fg_run(80);                        // reference: IRQ after retirement
    uint32_t dB = g_last_delta;
    uint32_t nB = g_irq_cnt - prev;
    printf("[F] reference (V=80): delta=%u irq=%u\n", (unsigned)dB, (unsigned)nB);

    uint32_t mism = 0, ndet = 0, nres = 0;
    for (uint32_t V = SWEEP_MIN; V <= SWEEP_MAX; V++) {
        g_isr_mepc = 0;
        uint32_t r = fg_run(V);
        uint32_t d = g_last_delta;
        uint32_t det = (g_isr_mepc == (uint32_t)fgdiv) ? 1u : 0u;
        g_deltas[V - SWEEP_MIN] = d;
        g_detach_mask[V - SWEEP_MIN] = det;
        if (det) ndet++;
        if (d != dB) mism++;
        if (r != 14u) nres++;
        printf("      V=%2u det=%u mepc=%08x res=%u delta=%u\n", (unsigned)V,
               (unsigned)det, (unsigned)g_isr_mepc, (unsigned)r, (unsigned)d);
    }
    printf("[F] sweep V=%u..%u: mismatched-deltas=%u detach-offsets=%u bad-results=%u\n",
           (unsigned)SWEEP_MIN, (unsigned)SWEEP_MAX, (unsigned)mism, (unsigned)ndet,
           (unsigned)nres);
    CHK("F.1 minstret delta is offset-independent over the detach/LoadEn sweep",
        mism == 0);
    CHK("F.2 the sweep actually contains detach offsets", ndet > 0);
    CHK("F.3 all foreground DIV results correct (100/7 = 14)", nres == 0);

    // ---------------- G: inhibited counter, detaching run ------------------
    wr_mcountinhibit(4u);                   // mcountinhibit.IR = 1
    g_isr_mepc = 0;
    uint32_t beforeG = rd_minstret();
    (void)fg_run(12);
    uint32_t afterG = rd_minstret();
    wr_mcountinhibit(0u);
    uint32_t detG = (g_isr_mepc == (uint32_t)fgdiv) ? 1u : 0u;
    printf("[G] inhibited: before=%u after=%u det=%u\n", (unsigned)beforeG,
           (unsigned)afterG, (unsigned)detG);
    CHK("G.1 inhibited detach happened", detG == 1u);
    CHK("G.2 minstret unchanged while inhibited (no spurious -1)", afterG == beforeG);

    // ---------------- H: minstret=0 + inhibited + detach -------------------
    // inhibit first, then zero the counter (the CSR write wins over any
    // residual event of the inhibiting instruction), so `beforeH` is
    // guaranteed to be 0 and no increment can follow while inhibited.
    wr_mcountinhibit(4u);
    wr_minstret(0u);
    g_isr_mepc = 0;
    uint32_t beforeH = rd_minstret();
    (void)fg_run(12);
    uint32_t afterH = rd_minstret();
    wr_mcountinhibit(0u);
    uint32_t detH = (g_isr_mepc == (uint32_t)fgdiv) ? 1u : 0u;
    printf("[H] minstret=0 inhibited: before=%u after=%u det=%u\n", (unsigned)beforeH,
           (unsigned)afterH, (unsigned)detH);
    CHK("H.1 inhibited detach happened", detH == 1u);
    CHK("H.2 zero counter does not underflow", (beforeH == 0u) && (afterH == 0u));

    // ---------------- I: consume-window redirect ---------------------------
    // Sequence:
    //   IRQ #1 hits the DIV at P -> detach; ISR#1 arms the timer for IRQ #2
    //   (which becomes pending because MIE=0 inside the handler) and returns
    //   normally to mepc = P  -> the CONSUME window opens.
    //   IRQ #2 is recognised at the DIV at P before it executes (mepc = P);
    //   ISR#2 rewrites mepc to redir_after and mrets -> execution continues
    //   at a different PC while the consume window was still open.
    //   A second call of the SAME static DIV (same PC) with new operands must
    //   recompute its own 1000/3 = 333 instead of consuming the stale payload.
    for (uint32_t i = 0; i < 4u; i++) g_isr_mepc_log[i] = 0u;
    g_irq_cnt = 0u;
    g_redirect_mode = 1u;
    g_redir_target = (uint32_t)redir_after;
    g_v2_arm = 8u;
    g_isr_mepc = 0;
    (void)rdiv_run(100u, 7u, 12u);
    uint32_t nIrq = g_irq_cnt;
    uint32_t mI1 = g_isr_mepc_log[0];
    uint32_t mI2 = g_isr_mepc_log[1];
    g_redirect_mode = 0u;
    g_v2_arm = 0u;
    uint32_t rI2 = rdiv_run(1000u, 3u, 100000u);
    *TMR_REG = 0u;                          // disarm the timer
    *TMR_VAL = 0u;
    printf("[I] two-stage redirect: irq=%u mepc1=%08x mepc2=%08x (div=%08x) second=%u\n",
           (unsigned)nIrq, (unsigned)mI1, (unsigned)mI2, (unsigned)redir_div,
           (unsigned)rI2);
    CHK("I.1 two IRQs delivered (detach + consume-window trap)", nIrq == 2u);
    CHK("I.2 first trap at the DIV PC (detach)", mI1 == (uint32_t)redir_div);
    CHK("I.3 second trap at the DIV PC before it executed", mI2 == (uint32_t)redir_div);
    CHK("I.4 second same-PC execution recomputes (333), no stale consume", rI2 == 333u);

    printf("GOLDEN_V3 %s fail=%u\n", g_fail ? "FAIL" : "PASS", (unsigned)g_fail);
    return g_fail ? 1 : 0;
}
