/*
 * Copyright (c) 2026 Antmicro
 *
 * This file is licensed under the MIT License.
 * Full license text is available in 'licenses/MIT.txt'.
 *
 * Synthetic MPU-heavy workload for Cortex-M (ARMv7-M PMSAv7), STM32F4 Discovery.
 * Two "tasks" with four private 1 KiB MPU regions each. Every "context switch" reprograms the
 * four regions the way RTOS ports do it, then the task works on its own memory.
 *   MODE 0: Zephyr-style: disable the MPU, write RNR/RBAR/RASR per region, enable the MPU.
 *   MODE 1: FreeRTOS-MPU-style: RBAR with the VALID bit and RASR per region, MPU stays enabled.
 * Every 1000 switches a line with a checksum is printed on USART2.
 */
#include <stdint.h>

#define REG(a)   (*(volatile uint32_t *)(a))
#define MPU_CTRL REG(0xE000ED94)
#define MPU_RNR  REG(0xE000ED98)
#define MPU_RBAR REG(0xE000ED9C)
#define MPU_RASR REG(0xE000EDA0)
#define USART2_SR REG(0x40004400)
#define USART2_DR REG(0x40004404)
#define USART2_CR1 REG(0x4000440C)

#ifndef MODE
#define MODE 0
#endif
#ifndef WORK
#define WORK 3000
#endif

#define REGION_WORDS 256 /* 1 KiB */
#define RASR_1K_RW (0x3u << 24 | 0x1u << 28 /* XN */ | 9u << 1 | 1u)

static uint32_t task_mem[2][4][REGION_WORDS] __attribute__((aligned(1024)));

static void dsb_isb(void)
{
    __asm volatile("dsb\n isb" ::: "memory");
}

static void putc_uart(char c)
{
    USART2_DR = (uint32_t)c;
}

static void print_line(uint32_t n, uint32_t sum)
{
    char buf[32];
    int i = 0;
    const char *hex = "0123456789abcdef";
    buf[i++] = 's';
    buf[i++] = ' ';
    for(int s = 28; s >= 0; s -= 4) {
        buf[i++] = hex[(n >> s) & 0xF];
    }
    buf[i++] = ' ';
    for(int s = 28; s >= 0; s -= 4) {
        buf[i++] = hex[(sum >> s) & 0xF];
    }
    buf[i++] = '\n';
    for(int j = 0; j < i; j++) {
        putc_uart(buf[j]);
    }
}

static void configure_task_regions(int t)
{
#if MODE == 0
    MPU_CTRL = 0;
    dsb_isb();
    for(int r = 0; r < 4; r++) {
        MPU_RNR = 4 + r;
        MPU_RBAR = (uint32_t)&task_mem[t][r][0];
        MPU_RASR = RASR_1K_RW;
    }
    MPU_CTRL = 0x5; /* ENABLE | PRIVDEFENA */
#else
    for(int r = 0; r < 4; r++) {
        MPU_RBAR = (uint32_t)&task_mem[t][r][0] | 0x10 /* VALID */ | (4 + r);
        MPU_RASR = RASR_1K_RW;
    }
#endif
    dsb_isb();
}

static uint32_t run_task(int t, uint32_t seed)
{
    uint32_t acc = seed;
    for(int r = 0; r < 4; r++) {
        uint32_t *m = task_mem[t][r];
        for(int i = 0; i < REGION_WORDS; i += 4) {
            m[i] += acc ^ (uint32_t)i;
            acc = acc * 1664525u + m[i];
        }
    }
    for(int i = 0; i < WORK; i++) {
        acc = (acc << 5) ^ (acc >> 3) ^ (uint32_t)i;
    }
    return acc;
}

int main(void)
{
    USART2_CR1 = (1u << 13) | (1u << 3); /* UE | TE */

    /* static regions: flash (RX) and SRAM (RW), as an RTOS would set up once */
    MPU_RNR = 0;
    MPU_RBAR = 0x08000000;
    MPU_RASR = (0x6u << 24) | (19u << 1) | 1u; /* 1 MiB, read-only */
    MPU_RNR = 1;
    MPU_RBAR = 0x20000000;
    MPU_RASR = (0x3u << 24) | (1u << 28) | (16u << 1) | 1u; /* 128 KiB, RW, XN */
    MPU_CTRL = 0x5;
    dsb_isb();

    uint32_t sum = 0;
    for(uint32_t n = 1;; n++) {
        int t = n & 1;
        configure_task_regions(t);
        sum = run_task(t, sum);
        if(n % 1000 == 0) {
            print_line(n, sum);
        }
    }
}

extern uint32_t _estack, _sbss, _ebss;

void reset_handler(void)
{
    for(uint32_t *p = &_sbss; p < &_ebss; p++) {
        *p = 0;
    }
    main();
    for(;;) { }
}

void default_handler(void)
{
    for(;;) { }
}

__attribute__((section(".vectors"))) const void *vectors[16] = {
    &_estack, reset_handler, default_handler, default_handler, default_handler, default_handler, default_handler, 0,
    0, 0, 0, default_handler, default_handler, 0, default_handler, default_handler,
};
