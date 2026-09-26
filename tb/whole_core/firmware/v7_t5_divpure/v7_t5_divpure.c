
// T5 S08e: pure-asm div result validation (no GCC operand juggling)
#include <stdio.h>
#include <stdint.h>
volatile uint32_t g_out[8];
int main(void) {
    // pure asm block computing several div/rem and storing raw results
    asm volatile(
      "li t0, 0xffffffff\n"
      "li t1, 3\n"
      "div t2, t0, t1\n"
      "la t3, g_out\n"
      "sw t2, 0(t3)\n"
      "li t4, 0x80000000\n"
      "li t5, 2\n"
      "divu t6, t4, t5\n"
      "sw t6, 4(t3)\n"
      "rem t0, t0, t1\n"
      "sw t0, 8(t3)\n"
      "li t0, 100\n"
      "li t1, 7\n"
      "remu t0, t0, t1\n"
      "sw t0, 12(t3)\n"
      "mul t0, t4, t1\n"
      "sw t0, 16(t3)\n"
      ::: "t0","t1","t2","t3","t4","t5","t6","memory");
    printf("d1=%08lx (exp 55555555) d2=%08lx (exp 40000000) r1=%08lx (exp 00000000) r2=%08lx (exp 00000002) m=%08lx (exp 80000000*7)\n",
      (unsigned long)g_out[0],(unsigned long)g_out[1],(unsigned long)g_out[2],
      (unsigned long)g_out[3],(unsigned long)g_out[4]);
    // C-level sanity with compiler div
    uint32_t a=0xffffffffu, b=3u;
    printf("cdiv=%08lx\n", (unsigned long)(a/b));
    printf("S08e: DONE\n");
    return 0;
}
