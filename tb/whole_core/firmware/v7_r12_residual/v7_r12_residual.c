// ===========================================================================
// v7_r12_residual.c  --  R12 residual implementation checks (whole-core gate)
// ===========================================================================
// Implementation-correctness micro-test (NOT a paper experiment).  Checks:
//   A) IRQ mid-flight -> detach:  mepc == the interrupted DIV PC (trap-to-self);
//      the ISR preserves the interrupted DIV/REM operands (B2 equivalence
//      contract), so the foreground result is the RETAINED value (no
//      recomputation); the ISR's own DIV/REM still yields its own result.
//      (A clobbering ISR would make the re-execution recompute instead -
//      guarded by the B2 equivalence check, see the unit T14 and b1dbg6.)
//   B) IRQ after the DIV retired -> no detach, result still correct,
//      mepc != the DIV PC (ordinary csr_save_id path).
//   C) minstret delta over the same deterministic region in A and B: isolates
//      the extra issue of the re-executed DIV (expected +1 before the counter
//      fix, 0 after).
//   D) same-PC alias: the SAME div instruction executed twice in a loop with
//      different operands; the second execution must not re-consume the first
//      result.
//   E) synchronous exception (illegal instruction): mepc == the faulting PC.
//
// Timer peripheral (mm_ram.sv): 0x1500_0000 = IRQ mask, 0x1500_0004 = delay.
// IRQ line 7 -> mcause 0x80000007.
// ===========================================================================
#include <stdint.h>
#include <stdio.h>

#define TMR_REG ((volatile uint32_t *)0x15000000)
#define TMR_VAL ((volatile uint32_t *)0x15000004)

volatile uint32_t g_fail;
volatile uint32_t g_irq_cnt;
volatile uint32_t g_isr_div, g_isr_mepc, g_isr_mcause;
volatile uint32_t g_last_delta;
volatile uint32_t g_exc_mepc, g_exc_cause;
volatile uint32_t g_results[2];
volatile uint32_t g_op_tab[4] = {100u, 7u, 1000u, 3u};

extern char v7_vec[];
extern void v7_hang(void);
extern char fgdiv[];    // address of the foreground DIV instruction
extern char loopdiv[];  // address of the loop DIV instruction
extern char ill_site[]; // address of the illegal instruction

extern uint32_t fg_run(uint32_t v); // -> div result; sets g_last_delta
extern void loop_run(uint32_t v, const uint32_t *tab, uint32_t *res);
extern void ill_fn(void);           // executes the illegal instruction at ill_site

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
// timer IRQ handler: records mepc/mcause, runs its own DIV, then deliberately
// clobbers t4/t5 (= the interrupted DIV's source registers) to prove that the
// retained result is used and not recomputed.
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_h\n.type v7_h,@function\n.option norvc\n.align 2\nv7_h:\n"
    " addi sp,sp,-32\n"
    " sw t0,0(sp)\n sw t1,4(sp)\n sw t2,8(sp)\n sw t3,12(sp)\n sw a0,16(sp)\n sw a1,20(sp)\n"
    " sw t4,24(sp)\n sw t5,28(sp)\n"   // B2: the ISR preserves the interrupted
                                       // DIV/REM operands (standard contract)
    " csrr t0,mepc\n la t3,g_isr_mepc\n sw t0,0(t3)\n"
    " csrr t0,mcause\n la t3,g_isr_mcause\n sw t0,0(t3)\n"
    " la t3,g_irq_cnt\n lw t0,0(t3)\n addi t0,t0,1\n sw t0,0(t3)\n"
    " li t4,1000\n li t5,3\n divu a0,t4,t5\n"
    " la t3,g_isr_div\n sw a0,0(t3)\n"
    " lw t0,0(sp)\n lw t1,4(sp)\n lw t2,8(sp)\n lw t3,12(sp)\n lw a0,16(sp)\n lw a1,20(sp)\n"
    " lw t4,24(sp)\n lw t5,28(sp)\n"
    " addi sp,sp,32\n mret\n");

// ---------------------------------------------------------------------------
// synchronous exception handler (illegal instruction)
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_exc\n.type v7_exc,@function\n.option norvc\n.align 2\nv7_exc:\n"
    " addi sp,sp,-32\n"
    " sw t0,0(sp)\n sw t1,4(sp)\n sw t2,8(sp)\n sw t3,12(sp)\n sw a0,16(sp)\n sw a1,20(sp)\n"
    " csrr t0,mepc\n la t3,g_exc_mepc\n sw t0,0(t3)\n"
    " csrr t0,mcause\n la t3,g_exc_cause\n sw t0,0(t3)\n"
    " csrr t0,mepc\n addi t0,t0,4\n csrw mepc,t0\n"
    " lw t0,0(sp)\n lw t1,4(sp)\n lw t2,8(sp)\n lw t3,12(sp)\n lw a0,16(sp)\n lw a1,20(sp)\n"
    " addi sp,sp,32\n mret\n");

// ---------------------------------------------------------------------------
// foreground sequence for cases A/B (identical instruction stream).
//   in : a0 = timer value V          out: a0 = div result, a1 = minstret delta
//   the measured region contains the ISR in BOTH cases (fixed delay >> IRQ
//   latency), so the only difference is the re-issued DIV itself.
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
    " div t6, t4, t5\n"                    // <- interrupted instruction (case A)
    " mv a7, t6\n"
    " li a5, 200\n"
    "1:\n addi a5, a5, -1\n bnez a5, 1b\n" // fixed deterministic delay
    " csrr a1, minstret\n"                 // ---- region end
    " sub a1, a1, a6\n"
    " la t0, g_last_delta\n sw a1, 0(t0)\n"
    " mv a0, a7\n"
    " ret\n");

// ---------------------------------------------------------------------------
// case D: the SAME div instruction (loopdiv) twice, different operands.
// ---------------------------------------------------------------------------
__asm__(
    ".global loop_run\n.type loop_run,@function\n.option norvc\n.align 2\n"
    "loop_run:\n"
    " mv a4, a1\n"                         // operand table
    " mv a5, a2\n"                         // result array
    " la t0, 0x15000000\n"
    " li t1, 0x80\n sw t1, 0(t0)\n"
    " mv t1, a0\n sw t1, 4(t0)\n"          // arm with V
    " li a6, 2\n"
    "1:\n"
    " lw t4, 0(a4)\n lw t5, 4(a4)\n"
    ".global loopdiv\nloopdiv:\n"
    " divu t6, t4, t5\n"
    " sw t6, 0(a5)\n"
    " addi a4, a4, 8\n addi a5, a5, 4\n"
    " addi a6, a6, -1\n bnez a6, 1b\n"
    " ret\n");

// illegal-instruction site: called as a normal function so that the exception
// return (mepc+4) lands on the trailing `ret`.
__asm__(
    ".global ill_fn\n.type ill_fn,@function\n.option norvc\n.align 2\nill_fn:\n"
    ".global ill_site\nill_site:\n"
    " .word 0x00000000\n"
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

    __asm__ volatile("csrw mtvec, %0" ::"r"((uint32_t)v7_vec | 1));
    __asm__ volatile("li t0, 0x80\n csrw mie, t0" ::: "t0");
    __asm__ volatile("csrsi mstatus, 0x8");

    (void)rd_minstret();

    // ---------------- case A : IRQ mid-flight (detach) --------------------
    uint32_t prev = g_irq_cnt;
    uint32_t rA = fg_run(12);
    uint32_t dA = g_last_delta;
    uint32_t mA = g_isr_mepc;
    uint32_t cA = g_isr_mcause;
    uint32_t nA = g_irq_cnt - prev;
    uint32_t iA = g_isr_div;

    printf("[A] detach: res=%u mepc=%08x mcause=%08x irq=%u isrdiv=%u delta=%u\n",
           (unsigned)rA, (unsigned)mA, (unsigned)cA, (unsigned)nA, (unsigned)iA,
           (unsigned)dA);
    CHK("A.1 timer IRQ delivered once", nA == 1);
    CHK("A.2 IRQ cause = machine timer (0x80000007)", cA == 0x80000007u);
    CHK("A.3 mepc == interrupted DIV PC (trap-to-self)", mA == (uint32_t)fgdiv);
    CHK("A.4 foreground result = retained 100/7 = 14 (ISR preserves operands)",
        rA == 14u);
    CHK("A.5 ISR own DIV = 1000/3 = 333", iA == 333u);

    // ---------------- case B : IRQ after the DIV retired -------------------
    g_isr_mepc = 0;
    g_isr_mcause = 0;
    prev = g_irq_cnt;
    uint32_t rB = fg_run(80);
    uint32_t dB = g_last_delta;
    uint32_t mB = g_isr_mepc;
    uint32_t nB = g_irq_cnt - prev;

    printf("[B] no-detach: res=%u mepc=%08x irq=%u delta=%u\n", (unsigned)rB,
           (unsigned)mB, (unsigned)nB, (unsigned)dB);
    CHK("B.1 timer IRQ delivered once", nB == 1);
    CHK("B.2 foreground result = 14", rB == 14u);
    CHK("B.3 no detach: mepc != DIV PC", mB != (uint32_t)fgdiv);

    // ---------------- case C : minstret delta (A vs B) --------------------
    printf("[C] minstret delta A=%u B=%u  A-B=%d\n", (unsigned)dA, (unsigned)dB,
           (int)(dA - dB));
    CHK("C.1 identical issued-instruction count (no extra issue)", dA == dB);

    // ---------------- case D : same-PC alias ------------------------------
    g_results[0] = 0xDEADBEEFu;
    g_results[1] = 0xDEADBEEFu;
    prev = g_irq_cnt;
    loop_run(12, (const uint32_t *)g_op_tab, (uint32_t *)g_results);
    uint32_t l0 = g_results[0];
    uint32_t l1 = g_results[1];
    uint32_t nD = g_irq_cnt - prev;
    printf("[D] loop same-PC: r0=%u r1=%u irq=%u (div pc=%08x)\n", (unsigned)l0,
           (unsigned)l1, (unsigned)nD, (unsigned)loopdiv);
    CHK("D.1 first (interrupted) instance = 100/7 = 14", l0 == 14u);
    CHK("D.2 second instance at the SAME PC = 1000/3 = 333 (no stale consume)",
        l1 == 333u);
    CHK("D.3 both instances differ", l0 != l1);

    // ---------------- case E : synchronous exception ----------------------
    g_exc_mepc = 0;
    g_exc_cause = 0;
    ill_fn();
    printf("[E] exception: mepc=%08x cause=%u (ill=%08x)\n", (unsigned)g_exc_mepc,
           (unsigned)g_exc_cause, (unsigned)ill_site);
    CHK("E.1 illegal-insn cause = 2", g_exc_cause == 2u);
    CHK("E.2 mepc == faulting instruction PC", g_exc_mepc == (uint32_t)ill_site);

    printf("R12_RESIDUAL %s fail=%u\n", g_fail ? "FAIL" : "PASS",
           (unsigned)g_fail);
    return g_fail ? 1 : 0;
}
