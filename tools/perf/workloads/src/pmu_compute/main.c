/*
 * Copyright (c) 2026 Antmicro
 *
 * This file is licensed under the MIT License.
 * Full license text is available in 'licenses/MIT.txt'.
 *
 * Synthetic CPU-bound workload for 32-bit Cortex-A (Cortex-A9) with the PMU configured by the guest.
 * Branchy integer code executes many short translation blocks.
 *   MODE 0: PMU disabled.
 *   MODE 1: cycle counter and an instructions-retired counter enabled (PMCR.E), no overflow interrupts.
 *   MODE 2: as MODE 1, plus overflow interrupts enabled in PMINTENSET (IRQs stay masked in the CPU).
 * Every 200000 iterations a line with a checksum is printed on the PL011 UART.
 */
#include <stdint.h>

#ifndef MODE
#define MODE 0
#endif

#define REG(a)    (*(volatile uint32_t *)(a))
#define UART_BASE 0x09000000
#define UART_DR   REG(UART_BASE + 0x00)
#define UART_CR   REG(UART_BASE + 0x30)

static void pmu_setup(void)
{
#if MODE >= 1
    uint32_t v;
    v = 0;     /* PMSELR = 0 */
    __asm volatile("mcr p15, 0, %0, c9, c12, 5" ::"r"(v));
    v = 0x08;  /* PMXEVTYPER0 = INST_RETIRED */
    __asm volatile("mcr p15, 0, %0, c9, c13, 1" ::"r"(v));
    v = (1u << 31) | 1u; /* PMCNTENSET: cycle counter, counter 0 */
    __asm volatile("mcr p15, 0, %0, c9, c12, 1" ::"r"(v));
#if MODE >= 2
    __asm volatile("mcr p15, 0, %0, c9, c14, 1" ::"r"(v)); /* PMINTENSET */
#endif
    v = 0x7;   /* PMCR: E | P | C */
    __asm volatile("mcr p15, 0, %0, c9, c12, 0" ::"r"(v));
#endif
}

static void print_line(uint32_t n, uint32_t sum)
{
    const char *hex = "0123456789abcdef";
    UART_DR = 'c';
    UART_DR = ' ';
    for(int s = 28; s >= 0; s -= 4) {
        UART_DR = hex[(n >> s) & 0xF];
    }
    UART_DR = ' ';
    for(int s = 28; s >= 0; s -= 4) {
        UART_DR = hex[(sum >> s) & 0xF];
    }
    UART_DR = '\n';
}

static uint32_t __attribute__((noinline)) step_a(uint32_t x) { return (x & 1) ? 3 * x + 1 : x >> 1; }
static uint32_t __attribute__((noinline)) step_b(uint32_t x) { return x ^ (x << 7) ^ (x >> 9); }
static uint32_t __attribute__((noinline)) step_c(uint32_t x) { return x > 1000 ? x - 997 : x + 13; }

static uint32_t kernel(uint32_t x)
{
    for(int i = 0; i < 16; i++) {
        switch(x & 3) {
        case 0: x = step_a(x); break;
        case 1: x = step_b(x); break;
        case 2: x = step_c(x); break;
        default: x = x * 2654435761u + 1; break;
        }
        if(x == 0) {
            x = 1;
        }
    }
    return x;
}

int main(void)
{
    UART_CR = 0x301; /* UARTEN | TXE | RXE */
    pmu_setup();
    uint32_t x = 12345, sum = 0;
    for(uint32_t n = 1;; n++) {
        x = kernel(x + n);
        sum += x;
        if(n % 200000 == 0) {
            print_line(n, sum);
        }
    }
}

extern uint32_t _sbss, _ebss;

__attribute__((naked, section(".start"))) void _start(void)
{
    __asm volatile("ldr sp, =_estack\n"
                   "b reset\n");
}

void reset(void)
{
    for(uint32_t *p = &_sbss; p < &_ebss; p++) {
        *p = 0;
    }
    main();
    for(;;) { }
}
