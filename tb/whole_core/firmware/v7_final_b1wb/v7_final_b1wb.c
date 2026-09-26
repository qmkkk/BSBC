// ===========================================================================
// v7_final_b1wb.c -- whole-core B1 directed test: detach under WB back-pressure
// ===========================================================================
// Sequence (Golden-Properties review B1):
//   (1) arm the timer; the timer-value store is accepted, then an INDEPENDENT
//       load (g_mem) is accepted with its response delayed by the testbench
//       (+bsbc_data_rvalid_delay=N); while the response is pending,
//       lsu_ready_wb = 0 -> wb_ready = 0.
//   (2) the DIVU at fb1wb_div enters EX in the same cycle the load is
//       accepted (ex_ready is still 1 because the LSU counter updates one
//       cycle later), so the DIV is in EX while wb_ready = 0.
//   (3) the IRQ fires in that window: the controller takes the BSBC detach
//       (mepc = fb1wb_div, episode started, div_abort asserted).
//       Pre-fix the EX cannot eject the DIV (ex_ready_o gated by wb_ready),
//       so the next cycle the still-in-EX DIV is seen as a competing
//       foreground request: abandon -> the divider re-accepts the same
//       instruction -> it commits (t6 = 0xffffffff) DURING the ISR, and
//       executes again after mret.  Post-fix the DIV is ejected atomically.
// Observables:
//   A1 one IRQ; A2 mepc == the DIV PC;
//   A3 the ISR (after a delay) observes t6 == 0xDEAD (post-fix; pre-fix the
//      stray commit writes 0xffffffff);
//   A4 the foreground result == 0xffffffff (retained/recomputed, both);
//   A5 minstret delta is compared by the runner against the +delay=0 control
//      run (pre-fix the stray retirement adds +1).
// Run twice by the runner: +bsbc_data_rvalid_delay=8 and =0 (control).
// ===========================================================================
#include <stdint.h>
#include <stdio.h>

#define TMR_REG ((volatile uint32_t *)0x15000000)
#define TMR_VAL ((volatile uint32_t *)0x15000004)

volatile uint32_t g_fail;
volatile uint32_t g_irq_cnt;
volatile uint32_t g_isr_mepc;
volatile uint32_t g_isr_t6;
volatile uint32_t g_fg_result;
volatile uint32_t g_mem;       // load source with the delayed response
volatile uint32_t g_delta;

extern char v7_vec[];
extern void v7_hang(void);
extern char fb1wb_div[];
extern uint32_t fb1wb_seq(uint32_t a, uint32_t b, uint32_t v);

static inline uint32_t rd_minstret(void) {
    uint32_t c;
    __asm__ volatile("csrr %0, minstret" : "=r"(c));
    return c;
}

__asm__(
    ".global v7_vec\n.option norvc\n.align 8\nv7_vec:\n"
    " j v7_exc\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_h\n"
    " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");

// ISR: full save/restore; record mepc; count; delay loop; observe live t6.
__asm__(
    ".global v7_h\n.type v7_h,@function\n.option norvc\n.align 2\nv7_h:\n"
    " addi sp,sp,-48\n"
    " sw t0,0(sp)\n sw t1,4(sp)\n sw t2,8(sp)\n sw t3,12(sp)\n sw t4,16(sp)\n sw t5,20(sp)\n"
    " sw t6,24(sp)\n sw a0,28(sp)\n sw a1,32(sp)\n sw a2,36(sp)\n sw ra,40(sp)\n"
    " csrr t0,mepc\n la t3,g_isr_mepc\n sw t0,0(t3)\n"
    " la t3,g_irq_cnt\n lw t0,0(t3)\n addi t0,t0,1\n sw t0,0(t3)\n"
    " li t2,60\n"                       // delay: let a (buggy) stray commit land
    "1: addi t2,t2,-1\n bnez t2,1b\n"
    " la t3,g_isr_t6\n sw t6,0(t3)\n"   // observe the DIV's rd (live t6)
    " lw t0,0(sp)\n lw t1,4(sp)\n lw t2,8(sp)\n lw t3,12(sp)\n lw t4,16(sp)\n lw t5,20(sp)\n"
    " lw t6,24(sp)\n lw a0,28(sp)\n lw a1,32(sp)\n lw a2,36(sp)\n lw ra,40(sp)\n"
    " addi sp,sp,48\n mret\n");

__asm__(
    ".global v7_exc\n.type v7_exc,@function\n.option norvc\n.align 2\nv7_exc:\n"
    " csrr t0,mepc\n addi t0,t0,4\n csrw mepc,t0\n mret\n");

// foreground: arm timer; independent load (delayed response); adjacent DIV.
__asm__(
    ".global fb1wb_seq\n.type fb1wb_seq,@function\n.option norvc\n.align 2\nfb1wb_seq:\n"
    " mv t4,a0\n mv t5,a1\n mv a4,a2\n"
    " csrr a6,minstret\n"
    " la t0,0x15000000\n li t1,0x80\n sw t1,0(t0)\n"   // mask (window drains earlier)
    " sw a4,4(t0)\n"                                   // timer value V
    " li t6,0xDEAD\n"                                  // marker: stale value expected post-fix
    " la t3,g_mem\n lw t3,0(t3)\n"                     // independent load, response delayed
    ".global fb1wb_div\nfb1wb_div:\n"
    " divu t6,t4,t5\n"                                 // the DIV (EX entry == load accept cycle)
    " mv a7,t6\n"
    " csrr a1,minstret\n sub a1,a1,a6\n la t0,g_delta\n sw a1,0(t0)\n"
    " la t0,0x15000000\n sw x0,0(t0)\n sw x0,4(t0)\n"  // disarm
    " mv a0,a7\n ret\n");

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
    g_isr_mepc = 0;
    g_isr_t6 = 0;
    g_mem = 0x5A5Au;

    __asm__ volatile("csrw mtvec, %0" ::"r"((uint32_t)v7_vec | 1));
    __asm__ volatile("li t0, 0x80\n csrw mie, t0" ::: "t0");
    __asm__ volatile("csrsi mstatus, 0x8");

    uint32_t r = fb1wb_seq(0xffffffffu, 1u, 13u);
    printf("[B1WB] irq=%u mepc=%08x (div=%08x) isr_t6=%08x fg=%u delta=%u\n",
           (unsigned)g_irq_cnt, (unsigned)g_isr_mepc, (unsigned)fb1wb_div,
           (unsigned)g_isr_t6, (unsigned)r, (unsigned)g_delta);
    CHK("A1 one IRQ delivered", g_irq_cnt == 1u);
    CHK("A2 mepc == the interrupted DIV PC", g_isr_mepc == (uint32_t)fb1wb_div);
    CHK("A3 ISR observes t6 == 0xDEAD (no stray commit before the ISR)",
        g_isr_t6 == 0xDEADu);
    CHK("A4 foreground result == 0xffffffff", r == 0xffffffffu);

    printf("FINAL_B1WB %s fail=%u\n", g_fail ? "FAIL" : "PASS", (unsigned)g_fail);
    return g_fail ? 1 : 0;
}
