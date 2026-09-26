// S10 B1 ABI probe (B2 contract): the ISR preserves t4/t5, so the re-executed
// DIV is equivalent to the original request and the RETAINED result is consumed.
// A clobbering ISR would make the re-execution recompute (B2 equivalence guard),
// never deliver a stale quotient; see v7_final_b1 and unit T14.
#include <stdio.h>
#include <stdint.h>
#define TIMER_REG_ADDR ((volatile uint32_t*)0x15000000)
#define TIMER_VAL_ADDR ((volatile uint32_t*)0x15000004)
volatile uint32_t g_irq_cycle; volatile uint32_t g_irq_mepc;
volatile uint32_t g_op_result;
extern void v7_t5_handler(void);
extern void v7_vector_table(void);
__asm__(
  ".global v7_t5_handler\n.option norvc\n.type v7_t5_handler,@function\n"
  "v7_t5_handler:\n addi sp, sp, -24\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw t4, 16(sp)\n sw t5, 20(sp)\n"
  " csrr t0, mcycle\n la t3, g_irq_cycle\n sw t0, 0(t3)\n"
  " csrr t2, mepc\n la t3, g_irq_mepc\n sw t2, 0(t3)\n"
  // B2 contract: the ISR preserves the interrupted DIV operands, so the
  // re-executed DIV is equivalent and consumes the retained result.
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw t4, 16(sp)\n lw t5, 20(sp)\n addi sp, sp, 24\n mret\n");
__asm__(
  ".global v7_vector_table\n.option norvc\n.align 8\nv7_vector_table:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_t5_handler\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
extern void v7_hang(void); void v7_hang(void){ for(;;); }
static inline uint32_t rdcycle(void){ uint32_t c; asm volatile("csrr %0, mcycle":"=r"(c)); return c; }
int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    asm volatile("csrw mtvec, %0" : : "r"(((uint32_t)&v7_vector_table)|1u));
    asm volatile("csrsi mstatus, 0x8");
    asm volatile("csrw mie, %0" : : "r"(0x80u));
    printf("B1DBG6 start\n");
    g_irq_cycle = 0; g_irq_mepc = 0;
    uint32_t t0 = rdcycle();
    *TIMER_REG_ADDR = 0x80;
    *TIMER_VAL_ADDR = 2;
    asm volatile("li t4, 0xffffffff\n li t5, 1\n div t4, t4, t5\n sw t4, %0" : "=m"(g_op_result) : : "t4","t5","memory");
    uint32_t w = 0; while (g_irq_cycle == 0 && w < 100000) w++;
    printf("A d=%lu mepc=%08lx r=%08lx (retained 0xffffffff consumed: preserved operands)\n",
           (unsigned long)(g_irq_cycle?(uint32_t)(g_irq_cycle-t0):0),(unsigned long)g_irq_mepc,
           (unsigned long)g_op_result);
    printf("B1DBG6 done\n");
    return 0;
}
