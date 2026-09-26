// P1 edge2 v3: exception-return same-PC hazard probe (separate exception entry, mepc+=4 skip)
#include <stdint.h>
#include <stdio.h>
#define TIMER_REG_ADDR ((volatile uint32_t*)0x15000000)
#define TIMER_VAL_ADDR ((volatile uint32_t*)0x15000004)
volatile uint32_t g_main_res, g_isr_res, g_irq_cnt, g_exc_cnt, g_saved_mepc;
__attribute__((noinline)) uint32_t helper_div(uint32_t a, uint32_t b){
  uint32_t r;
  __asm__ volatile("mv t4, %1\n mv t5, %2\n divu t4, t4, t5\n mv %0, t4" : "=r"(r) : "r"(a), "r"(b) : "t4","t5");
  return r;
}
extern void v7_e2_vec(void); extern void v7_hang(void);
extern uint32_t helper_div(uint32_t, uint32_t);
__asm__(
  ".global v7_e2_vec\n.option norvc\n.align 8\nv7_e2_vec:\n"
  " j v7_e2_exc\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_e2_h\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_e2_exc\n.type v7_e2_exc,@function\nv7_e2_exc:\n"
  " addi sp, sp, -8\n sw t0, 0(sp)\n sw t1, 4(sp)\n"
  " csrr t0, mepc\n addi t0, t0, 4\n csrw mepc, t0\n"
  " la t1, g_exc_cnt\n lw t0, 0(t1)\n addi t0, t0, 1\n sw t0, 0(t1)\n"
  " lw t0, 0(sp)\n lw t1, 4(sp)\n addi sp, sp, 8\n mret\n");
__asm__(
  ".global v7_e2_h\n.type v7_e2_h,@function\nv7_e2_h:\n"
  " addi sp, sp, -40\n sw t0, 0(sp)\n sw t1, 4(sp)\n sw t2, 8(sp)\n sw t3, 12(sp)\n sw t4, 16(sp)\n sw t5, 20(sp)\n sw t6, 24(sp)\n sw ra, 28(sp)\n sw a0, 32(sp)\n sw a1, 36(sp)\n"
  " csrr t0, mepc\n la t3, g_saved_mepc\n sw t0, 0(t3)\n"
  " la t3, g_irq_cnt\n lw t0, 0(t3)\n addi t0, t0, 1\n sw t0, 0(t3)\n"
  " li t0, 60\n1:\n addi t0, t0, -1\n bnez t0, 1b\n"
  " ecall\n"  // synchronous trap (mcause=11), skipped by mepc+=4
  " li a0, 100\n li a1, 7\n call helper_div\n"
  " mv t6, a0\n la t3, g_isr_res\n sw t6, 0(t3)\n"
  " csrr t0, mepc\n la t3, g_saved_mepc\n lw t3, 0(t3)\n csrw mepc, t3\n"  // restore IRQ mepc before mret
  " lw t0, 0(sp)\n lw t1, 4(sp)\n lw t2, 8(sp)\n lw t3, 12(sp)\n lw t4, 16(sp)\n lw t5, 20(sp)\n lw t6, 24(sp)\n lw ra, 28(sp)\n lw a0, 32(sp)\n lw a1, 36(sp)\n addi sp, sp, 40\n mret\n");
void v7_hang(void){ for(;;); }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  printf("E2 start\n");
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_e2_vec | 1));
  __asm__ volatile("csrsi mstatus, 0x8");
  __asm__ volatile("csrw mie, %0" :: "r"(0x80u));
  g_irq_cnt = 0; g_exc_cnt = 0;
  *TIMER_VAL_ADDR = 20; *TIMER_REG_ADDR = 0x80;
  g_main_res = helper_div(0xffffffff, 1);
  uint32_t w = 0; while (g_irq_cnt == 0 && w < 300000) w++;
  uint32_t ok = 1;
  if (g_main_res != 0xffffffffu) { printf("FAIL main res=%08x",(unsigned)g_main_res); ok=0; }
  if (g_isr_res != 14u) { printf("FAIL isr res=%08x (exp 14)",(unsigned)g_isr_res); ok=0; }
  if (g_exc_cnt != 1) { printf("FAIL exc=%u",(unsigned)g_exc_cnt); ok=0; }
  printf("EDGE2 %s", ok?"PASS":"FAIL");
  return ok ? 0 : 1;
}