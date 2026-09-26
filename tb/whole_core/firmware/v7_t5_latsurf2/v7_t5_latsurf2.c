
// T5 S08b: IRQ latency surface - op x operand-class plateau
// For each op and operand pair, scan small V (IRQ asserts during op) -> plateau d = op_duration + fixed overhead
#include <stdio.h>
#include <stdint.h>
#define TIMER_REG_ADDR ((volatile uint32_t*)0x15000000)
#define TIMER_VAL_ADDR ((volatile uint32_t*)0x15000004)

volatile uint32_t g_irq_cycle; volatile uint32_t g_irq_mcause; volatile uint32_t g_irq_mepc;
volatile uint32_t g_op_result;
extern void v7_t5_handler(void);
extern void v7_vector_table(void);
__asm__(
  ".global v7_t5_handler\n.option norvc\n.type v7_t5_handler,@function\n"
  "v7_t5_handler:\n csrr t0, mcycle\n la t3, g_irq_cycle\n sw t0, 0(t3)\n"
  " csrr t1, mcause\n la t3, g_irq_mcause\n sw t1, 0(t3)\n"
  " csrr t2, mepc\n la t3, g_irq_mepc\n sw t2, 0(t3)\n mret\n");
__asm__(
  ".global v7_vector_table\n.option norvc\n.align 8\nv7_vector_table:\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_t5_handler\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
extern void v7_hang(void); void v7_hang(void){ for(;;); }
static inline uint32_t rdcycle(void){ uint32_t c; asm volatile("csrr %0, mcycle":"=r"(c)); return c; }

// scan V in {2,4,6,8}, report min d (=plateau) for op with operands via asm
#define SCAN_OP2(name, opsetup, opbody) \
    do { \
        uint32_t min_d = 0xffffffffu; uint32_t mep=0; \
        for (uint32_t V = 2; V <= 8; V += 2) { \
            g_irq_cycle = 0; g_irq_mcause = 0; g_irq_mepc = 0; \
            uint32_t t0 = rdcycle(); \
            *TIMER_REG_ADDR = 0x80; \
            *TIMER_VAL_ADDR = V; \
            asm volatile(opsetup "\n" opbody "\n sw t4, %0" : "=m"(g_op_result) : : "t4", "t5", "memory"); \
            uint32_t waited = 0; \
            while (g_irq_cycle == 0 && waited < 100000) { waited++; } \
            if (g_irq_cycle != 0) { uint32_t d=(uint32_t)(g_irq_cycle - t0); if(d<min_d){min_d=d; mep=g_irq_mepc;} } \
            else printf("%s V=%lu NO_IRQ\n", name,(unsigned long)V); \
        } \
        printf("%s plateau=%lu mepc=%08lx r=%08lx\n", name,(unsigned long)min_d,(unsigned long)mep,(unsigned long)g_op_result); \
    } while(0)

int main(void) {
    asm volatile("csrw mtvec, %0" : : "r"(((uint32_t)&v7_vector_table)|1u));
    asm volatile("csrsi mstatus, 0x8");
    asm volatile("csrw mie, %0" : : "r"(0x80u));
    printf("T5S08b: op x operand-class plateau\n");
    // div variants
    SCAN_OP2("div_ffffffff_1", "li t4, 0xffffffff\n li t5, 1", "div t4, t4, t5");
    SCAN_OP2("div_ffffffff_3", "li t4, 0xffffffff\n li t5, 3", "div t4, t4, t5");
    SCAN_OP2("div_ffffffff_80000000", "li t4, 0xffffffff\n li t5, 0x80000000", "div t4, t4, t5");
    SCAN_OP2("div_12345678_100", "li t4, 0x12345678\n li t5, 100", "div t4, t4, t5");
    SCAN_OP2("div_7fffffff_2", "li t4, 0x7fffffff\n li t5, 2", "div t4, t4, t5");
    SCAN_OP2("div_55555555_7", "li t4, 0x55555555\n li t5, 7", "div t4, t4, t5");
    // divu
    SCAN_OP2("divu_ffffffff_80000000", "li t4, 0xffffffff\n li t5, 0x80000000", "divu t4, t4, t5");
    SCAN_OP2("divu_ffffffff_3", "li t4, 0xffffffff\n li t5, 3", "divu t4, t4, t5");
    SCAN_OP2("divu_80000000_2", "li t4, 0x80000000\n li t5, 2", "divu t4, t4, t5");
    // rem
    SCAN_OP2("rem_ffffffff_7", "li t4, 0xffffffff\n li t5, 7", "rem t4, t4, t5");
    SCAN_OP2("rem_ffffffff_80000000", "li t4, 0xffffffff\n li t5, 0x80000000", "rem t4, t4, t5");
    SCAN_OP2("rem_12345678_100", "li t4, 0x12345678\n li t5, 100", "rem t4, t4, t5");
    // remu
    SCAN_OP2("remu_ffffffff_80000000", "li t4, 0xffffffff\n li t5, 0x80000000", "remu t4, t4, t5");
    SCAN_OP2("remu_ffffffff_3", "li t4, 0xffffffff\n li t5, 3", "remu t4, t4, t5");
    // mulh family
    SCAN_OP2("mulh_12345678_9abcdef0", "li t4, 0x12345678\n li t5, 0x9abcdef0", "mulh t4, t4, t5");
    SCAN_OP2("mulhsu_12345678_9abcdef0", "li t4, 0x12345678\n li t5, 0x9abcdef0", "mulhsu t4, t4, t5");
    SCAN_OP2("mulhu_12345678_9abcdef0", "li t4, 0x12345678\n li t5, 0x9abcdef0", "mulhu t4, t4, t5");
    // alu single-cycle reference
    SCAN_OP2("alu_add", "li t4, 0x12345678\n li t5, 1", "add t4, t4, t5");
    printf("T5S08b: DONE\n");
    return 0;
}
