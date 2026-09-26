// P1 probe: standalone ecall trap (no IRQ) -> does the base-trap path work?
#include <stdio.h>
#include <stdint.h>
volatile uint32_t g_exc_cnt;
extern void v7_ex_vec(void); extern void v7_hang(void);
__asm__(
  ".global v7_ex_vec\n.option norvc\n.align 8\nv7_ex_vec:\n"
  " j v7_ex_exc\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n"
  " j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n j v7_hang\n");
__asm__(
  ".global v7_ex_exc\n.type v7_ex_exc,@function\nv7_ex_exc:\n"
  " addi sp, sp, -8\n sw t0, 0(sp)\n"
  " csrr t0, mepc\n addi t0, t0, 4\n csrw mepc, t0\n"
  " la t0, g_exc_cnt\n lw t0, 0(t0)\n addi t0, t0, 1\n la t0, g_exc_cnt\n lw t0, 0(t0)\n"
  " lw t0, 0(sp)\n addi sp, sp, 8\n mret\n");
void v7_hang(void){ for(;;); }
int main(void){
  setvbuf(stdout, NULL, _IONBF, 0);
  __asm__ volatile("csrw mtvec, %0" :: "r"((uint32_t)&v7_ex_vec | 1));
  g_exc_cnt = 0;
  __asm__ volatile("ecall");
  printf("PROBE done exc=%u",(unsigned)g_exc_cnt);
  return 0;
}