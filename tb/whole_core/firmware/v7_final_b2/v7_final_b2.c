// ===========================================================================
// v7_final_b2: whole-core B2-late directed test (busy-window form).
//
// Scenario (external-acceptance counter-example, whole-core form):
//   foreground DIVU(0xffffffff, 1) at the fixed PC fb2_div is detached by a
//   very early timer IRQ (TMR_VAL=6 -> the DIV is mid-DIVIDE and, because the
//   ISR is only 12 instructions, the outer mret re-opens fb2_div while the
//   background division is STILL RUNNING: bg_valid_q==0, remaining ~6).
//   The ISR CLOBBERS t4/t5 (mode 0) or RESTORES them (mode 1).
//
//   - clobber: the re-executed DIVU(100,7) mismatches the saved request
//     (bg_req_mism) while the divider still owns the stale computation ->
//     B2-late semantics: bg_abort_stale aborts the in-flight division and the
//     request completes with its own 100/7 = 14.  Pre-fix (c58ad54): the old
//     quotient 0xffffffff was delivered instead.
//   - restore: the re-executed DIVU is equivalent; with no captured payload
//     and the divider busy it waits and completes with 0xffffffff (its own
//     result, via the finish window).
//   - control: timer armed with a huge value; no IRQ; plain 0xffffffff/1.
//
// The foreground region and the ISR are written in assembly so that the ISR's
// register usage (t0/t3) cannot corrupt compiler-generated code: the ISR can
// only fire inside the assembly region.  Checks: clobber==14, restore==0x
// ffffffff, control==0xffffffff, minstret(clobber)==minstret(restore),
// delta(IRQ)-delta(ctrl)==K_ISR1 (objdump-counted below).
// ===========================================================================
#include <stdint.h>
#include <stdio.h>

#define TMR_REG 0x15000000u
#define TMR_VAL 0x15000004u

// K_ISR1 = extra retired instructions in an IRQ run vs the control: 12 =
// the ISR's executed path (12 instructions, both modes equal; objdump-
// verified).  The vector-table jump is NOT counted by minstret in the trap
// response (measured: delta(IRQ)-delta(ctrl) == 12, stable across repeats).
#define K_ISR1 12u

volatile uint32_t g_fail;
volatile uint32_t g_restore_ops;
volatile uint32_t g_fg_result;
volatile uint32_t g_delta0, g_delta1, g_delta2;

extern char v7_vec[];
extern void v7_hang(void);
extern uint32_t fb2_region(uint32_t fg_ptr, uint32_t mode);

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
// IRQ handler: clobbers (mode 0) or restores (mode 1) the interrupted DIV
// operands t4/t5.  Exactly 12 instructions in both modes.  Uses only t0/t3
// (and t4/t5) - safe because the foreground region is assembly.
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_h\n.type v7_h,@function\n.option norvc\n.align 2\nv7_h:\n"
    " addi sp,sp,-8\n"
    " sw t4,0(sp)\n sw t5,4(sp)\n"
    " la t3,g_restore_ops\n lw t0,0(t3)\n beqz t0,4f\n"
    " lw t4,0(sp)\n lw t5,4(sp)\n nop\n j 5f\n"
    "4:\n"
    " li t4,100\n li t5,7\n nop\n j 5f\n"
    "5:\n"
    " addi sp,sp,8\n"
    " mret\n");

__asm__(
    ".global v7_exc\n.type v7_exc,@function\n.option norvc\n.align 2\nv7_exc:\n"
    " csrr t0,mepc\n addi t0,t0,4\n csrw mepc,t0\n mret\n");

// ---------------------------------------------------------------------------
// Foreground region (assembly): arm the timer (mode 9 -> huge value, no IRQ),
// init t6, compute DIVU(0xffffffff,1) at the fixed PC, store the result to
// *(uint32_t*)a0, disarm.  The ISR can only fire while this runs.
// ---------------------------------------------------------------------------
__asm__(
    ".global fb2_region\n.type fb2_region,@function\n.option norvc\n.align 2\nfb2_region:\n"
    " li t3,0x15000000\n li t0,0x80\n sw t0,0(t3)\n"
    " li t2,6\n li t0,0x40000000\n"
    " bne a1,t0,1f\n"                        // mode==9 -> control (no IRQ)
    " li t2,0x40000000\n"
    "1:\n"
    " sw t2,4(t3)\n"
    " li t6,0xdeadbeef\n"
    " li t4,0xffffffff\n li t5,1\n"
    ".global fb2_div\nfb2_div:\n"
    " divu t6,t4,t5\n"
    " sw t6,0(a0)\n"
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

// one full sequence
static uint32_t run_seq(uint32_t mode, uint32_t *fg) {
    uint32_t before = rd_minstret();
    g_restore_ops = (mode == 0u) ? 0u : 1u;    // 9 also lands in restore path
    fb2_region((uint32_t)fg, mode == 9u ? 0x40000000u : 0u);
    g_restore_ops = 0u;
    return rd_minstret() - before;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    g_fail = 0;
    g_restore_ops = 0;
    g_fg_result = 0;

    __asm__ volatile("csrw mtvec, %0" ::"r"((uint32_t)v7_vec | 1));
    __asm__ volatile("li t0, 0x80\n csrw mie, t0" ::: "t0");
    __asm__ volatile("csrsi mstatus, 0x8");

    uint32_t fg0, fg1, fg2;
    g_delta1 = run_seq(0u, &fg1);        // clobber mode
    g_delta2 = run_seq(1u, &fg2);        // restore mode
    g_delta0 = run_seq(9u, &fg0);        // control: no IRQ
    g_fg_result = fg1;

    uint32_t d1a, d2a, d1b, d2b;
    d1a = run_seq(0u, &fg1);
    d2a = run_seq(1u, &fg2);
    d1b = run_seq(0u, &fg1);
    d2b = run_seq(1u, &fg2);

    CHK("A1 clobbered re-execution recomputes 100/7 = 14 (no stale quotient)",
        fg1 == 14u);
    CHK("A2 restored re-execution delivers its own 0xffffffff",
        fg2 == 0xffffffffu);
    CHK("A3 control delivers 0xffffffff", fg0 == 0xffffffffu);
    CHK("A4 minstret: clobber and restore modes retire the same count "
        "(stable across repeats)", g_delta1 == g_delta2 && d1a == d2a &&
        d1b == d2b);
    CHK("A5 minstret delta(IRQ) - delta(control) == K_ISR1",
        (g_delta1 - g_delta0) == K_ISR1 && (d1a - g_delta0) == K_ISR1);

    printf("FINAL_B2 %s fail=%u\n", g_fail ? "FAIL" : "PASS", (unsigned)g_fail);
    printf("FINAL_B2 fg1=%u fg2=%08x fg0=%08x "
           "d1=%u/%u/%u d2=%u/%u/%u d0=%u\n",
           (unsigned)fg1, (unsigned)fg2, (unsigned)fg0,
           (unsigned)g_delta1, (unsigned)d1a, (unsigned)d1b,
           (unsigned)g_delta2, (unsigned)d2a, (unsigned)d2b,
           (unsigned)g_delta0);
    return g_fail ? 1 : 0;
}
