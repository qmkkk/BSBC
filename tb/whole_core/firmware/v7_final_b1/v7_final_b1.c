// ===========================================================================
// v7_final_b1.c -- Final-round B1 whole-core reachability test
// ===========================================================================
// Sequence (external review counterexample, whole core):
//   (1) foreground calls fb1_helper(0xffffffff, 1); the DIVU at the fixed PC
//       fb1_div is detached by IRQ1 (mepc = fb1_div); the divider finishes in
//       the background and 0xffffffff is retained.
//   (2) ISR1 (no divider use) arms the timer for IRQ2 (pending while MIE=0),
//       records mepc, returns normally to mepc = fb1_div -> BG_CONSUME.
//   (3) IRQ2 is taken BEFORE the original DIV re-enters EX (mepc = fb1_div);
//       depth becomes 2.
//   (4) ISR2 calls the SAME static helper with (100, 7): its DIVU at fb1_div
//       must be an ordinary request -> result 14 (NOT the retained 0xffffffff).
//   (5) ISR2 returns to mepc = fb1_div; the ORIGINAL DIV re-executes and must
//       consume the retained 0xffffffff; the foreground observes it.
//
// Discriminating oracles (buggy RTL would fail):
//   A4 ISR2 helper result == 14          (buggy: 0xffffffff stale consume)
//   A5 clobber mode: the original re-execution recomputes with the clobbered
//      operands (100/7 = 14); B2 forbids delivering the pre-interrupt quotient
//   B1 restore mode: the preserved operands make the re-execution equivalent
//      -> the retained 0xffffffff is consumed
//   A6 minstret consistency with a no-IRQ2 control run + counted ISR2
//      retired-instruction constant (see K_ISR2 below).
// The timer is disarmed and the episode fully consumed between the runs.
// and run 2 (control, IRQ2 off), so both runs are self-contained.
// ===========================================================================
#include <stdint.h>
#include <stdio.h>

#define TMR_REG ((volatile uint32_t *)0x15000000)
#define TMR_VAL ((volatile uint32_t *)0x15000004)

// K_ISR2 = number of extra retired instructions in an IRQ2 run vs the control:
//   IRQ2 vector jump (1) + ISR2 executed path (52) + the 4-instruction
//   mode-selection overhead + the 4-instruction clobber/restore block.
//   Both ISR2 modes (clobber and restore) retire the same instruction count.
//   Counted from the firmware disassembly (objdump-verified); measured below.
#define K_ISR2 61u

volatile uint32_t g_fail;
volatile uint32_t g_irq_cnt;
volatile uint32_t g_isr_mepc[4];
volatile uint32_t g_isr_mcause;
volatile uint32_t g_isr2_helper;
volatile uint32_t g_fg_result;
volatile uint32_t g_v2_arm;
volatile uint32_t g_restore_ops;   // 1: ISR2 restores the interrupted operands
                                   // 0: ISR2 clobbers them (B2 guard mode)
volatile uint32_t g_delta1, g_delta0;
volatile uint32_t g_delta2;

extern char v7_vec[];
extern void v7_hang(void);
extern char fb1_div[];
extern uint32_t fb1_helper(uint32_t a, uint32_t b);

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
// IRQ handler: IRQ1 arms IRQ2 (pending during the handler); IRQ2 calls the
// SAME static helper (same PC as the interrupted DIV) with (100,7).
// Full save/restore of every register it touches (incl. ra, t4/t5/t6).
// ---------------------------------------------------------------------------
__asm__(
    ".global v7_h\n.type v7_h,@function\n.option norvc\n.align 2\nv7_h:\n"
    " addi sp,sp,-48\n"
    " sw t0,0(sp)\n sw t1,4(sp)\n sw t2,8(sp)\n sw t3,12(sp)\n sw t4,16(sp)\n sw t5,20(sp)\n"
    " sw t6,24(sp)\n sw a0,28(sp)\n sw a1,32(sp)\n sw a2,36(sp)\n sw ra,40(sp)\n"
    " la t3,g_irq_cnt\n lw t1,0(t3)\n"
    " csrr t0,mepc\n"
    " la t2,g_isr_mepc\n slli t3,t1,2\n add t2,t2,t3\n sw t0,0(t2)\n"
    " csrr t0,mcause\n la t3,g_isr_mcause\n sw t0,0(t3)\n"
    " addi t1,t1,1\n la t3,g_irq_cnt\n sw t1,0(t3)\n"
    " li t3,1\n bne t1,t3,2f\n"
    " la t3,g_v2_arm\n lw t2,0(t3)\n beqz t2,2f\n"
    " la t3,0x15000000\n li t0,0x80\n sw t0,0(t3)\n sw t2,4(t3)\n"
    "2:\n"
    " li t3,2\n bne t1,t3,3f\n"
    " li a0,100\n li a1,7\n call fb1_helper\n"
    " la t3,g_isr2_helper\n sw a0,0(t3)\n"
    " la t3,g_restore_ops\n lw t0,0(t3)\n beqz t0,4f\n"
    " lw t4,16(sp)\n lw t5,20(sp)\n nop\n nop\n"   // restore mode (4 instrs)
    " j 5f\n"
    "4:\n"
    " li t4,100\n li t5,7\n sw t4,16(sp)\n sw t5,20(sp)\n"  // clobber (4 instrs)
    " j 5f\n"
    "5:\n"
    "3:\n"
    " lw t0,0(sp)\n lw t1,4(sp)\n lw t2,8(sp)\n lw t3,12(sp)\n lw t4,16(sp)\n lw t5,20(sp)\n"
    " lw t6,24(sp)\n lw a0,28(sp)\n lw a1,32(sp)\n lw a2,36(sp)\n lw ra,40(sp)\n"
    " addi sp,sp,48\n mret\n");

__asm__(
    ".global v7_exc\n.type v7_exc,@function\n.option norvc\n.align 2\nv7_exc:\n"
    " csrr t0,mepc\n addi t0,t0,4\n csrw mepc,t0\n mret\n");

// ---------------------------------------------------------------------------
// helper with the DIVU at a fixed PC
// ---------------------------------------------------------------------------
__asm__(
    ".global fb1_helper\n.type fb1_helper,@function\n.option norvc\n.align 2\nfb1_helper:\n"
    " mv t4,a0\n mv t5,a1\n"
    ".global fb1_div\nfb1_div:\n"
    " divu t6,t4,t5\n"
    " mv a0,t6\n"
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

// one full sequence: arm V1 (IRQ1) and V2 (IRQ2, armed inside ISR1), call the
// helper, store the result, disarm.  Both runs always arm V2 so ISR1 retires
// an identical instruction count; the control uses a huge V2 that can never
// fire inside the region (the timer is disarmed at the end of the region).
static uint32_t run_seq(uint32_t v2, uint32_t *fg) {
    uint32_t before = rd_minstret();
    g_v2_arm = v2;
    *TMR_REG = 0x80u;                    // timer irq mask (line 7)
    *TMR_VAL = 12u;                      // IRQ1 hits the DIV mid-flight
    uint32_t r = fb1_helper(0xffffffffu, 1u);
    *fg = r;
    *TMR_REG = 0u;                       // disarm
    *TMR_VAL = 0u;
    g_v2_arm = 0u;
    return rd_minstret() - before;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    g_fail = 0;
    g_irq_cnt = 0;
    g_isr2_helper = 0;
    g_fg_result = 0;
    g_v2_arm = 0;

    __asm__ volatile("csrw mtvec, %0" ::"r"((uint32_t)v7_vec | 1));
    __asm__ volatile("li t0, 0x80\n csrw mie, t0" ::: "t0");
    __asm__ volatile("csrsi mstatus, 0x8");

    // ---- run 1: with IRQ2, ISR2 CLOBBERS the interrupted operands (B2 guard) ----
    g_restore_ops = 0u;
    uint32_t r1;
    g_delta1 = run_seq(8u, &r1);
    uint32_t nIrq = g_irq_cnt;
    uint32_t m1 = g_isr_mepc[0];
    uint32_t m2 = g_isr_mepc[1];
    uint32_t h2 = g_isr2_helper;
    printf("[B1] run1(clobber) irq=%u mepc1=%08x mepc2=%08x (div=%08x) isr2_helper=%u fg=%u delta=%u\n",
           (unsigned)nIrq, (unsigned)m1, (unsigned)m2, (unsigned)fb1_div, (unsigned)h2,
           (unsigned)r1, (unsigned)g_delta1);
    CHK("A1 two IRQs delivered", nIrq == 2u);
    CHK("A2 IRQ1 mepc == the DIV PC (detach)", m1 == (uint32_t)fb1_div);
    CHK("A3 IRQ2 mepc == the DIV PC (trap before re-execution)", m2 == (uint32_t)fb1_div);
    CHK("A4 ISR2 same-PC helper result = 14 (its own computation)", h2 == 14u);
    CHK("A5 clobbered re-execution recomputes t4/t5 = 100/7 = 14 (no stale quotient)",
        r1 == 14u);

    // ---- run 2: with IRQ2, ISR2 RESTORES the interrupted operands (consume) ----
    g_irq_cnt = 0;
    g_isr_mepc[0] = 0;
    g_isr_mepc[1] = 0;
    g_restore_ops = 1u;
    uint32_t r2;
    g_delta2 = run_seq(8u, &r2);
    printf("[B1] run2(restore) irq=%u fg=%u delta=%u\n", (unsigned)g_irq_cnt,
           (unsigned)r2, (unsigned)g_delta2);
    CHK("B1 restored re-execution consumes the retained 0xffffffff", r2 == 0xffffffffu);

    // ---- run 3: control, IRQ2 never fires ----
    g_irq_cnt = 0;
    g_isr_mepc[0] = 0;
    g_isr_mepc[1] = 0;
    uint32_t r0;
    g_delta0 = run_seq(0x100000u, &r0);
    printf("[B1] run3(ctrl) irq=%u fg=%u delta=%u\n", (unsigned)g_irq_cnt,
           (unsigned)r0, (unsigned)g_delta0);
    CHK("C1 control: one IRQ", g_irq_cnt == 1u);
    CHK("C2 control: foreground consumes retained 0xffffffff", r0 == 0xffffffffu);
    CHK("A6a minstret: clobber and restore modes retire the same count",
        g_delta1 == g_delta2);
    CHK("A6b minstret delta(IRQ2) - delta(control) == ISR2 retired count",
        (g_delta2 - g_delta0) == K_ISR2);

    printf("FINAL_B1 %s fail=%u\n", g_fail ? "FAIL" : "PASS", (unsigned)g_fail);
    return g_fail ? 1 : 0;
}
