//
// Copyright (c) 2026 Antmicro
//
// This file is licensed under the MIT License.
// Full license text is available in 'licenses/MIT.txt'.
//
// Test of the inline TLB lookup of tlib's aarch64 TCG backend: writes tlb_cases.s with one function per kind of guest
// memory access (size, signedness, MMU mode). run_tlb.c calls them with different addresses and TLB contents.
// Compile with -DTARGET_LONG_BITS=32|64 and optionally -DTARGET_WORDS_BIGENDIAN, like tlib itself.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

//  C symbols have a leading underscore in Mach-O object files, but not in ELF ones
#ifdef __APPLE__
#define SYMBOL_PREFIX "_"
#else
#define SYMBOL_PREFIX ""
#endif

#include "tlb_layout.h"

typedef struct {
    uint8_t *code_ptr;
    uint8_t use_tlb;
    uint8_t stores_cancel_reservations;
} TCGContext;
typedef int TCGReg;
typedef int TCGType;
typedef long tcg_target_long;
typedef unsigned long tcg_target_ulong;
typedef unsigned long TCGArg;
enum { TCG_TYPE_I32, TCG_TYPE_I64, TCG_TYPE_PTR = TCG_TYPE_I64 };
enum { TCG_REG_R0, TCG_REG_R1, TCG_REG_R2 };
enum { TCG_COND_EQ, TCG_COND_NE };
enum { COND_EQ, COND_NE };
static const uint8_t tcg_cond_to_arm_cond[] = { [TCG_COND_EQ] = COND_EQ, [TCG_COND_NE] = COND_NE };
#define TCG_TMP_REG      28
#define TCG_AREG0        27
#define TCG_REG_RZR      31
#define TCG_MO_ST_LD     0
#define tcg_abortf(...)  abort()
#define tlib_abortf(...) abort()
#define tlib_assert(x)   do { if(!(x)) abort(); } while(0)
#define likely(x)        (x)
#define TARGET_PAGE_SIZE (1ull << TARGET_PAGE_BITS)
#define TARGET_PAGE_MASK ~(TARGET_PAGE_SIZE - 1)

//  The helpers are identified by small numbers, a call of one is emitted as BRK #n and printed as a BL to its symbol
static struct {
    long ldb, ldw, ldl, ldq, stb, stw, stl, stq;
} tcg_helpers = { 1, 2, 3, 4, 5, 6, 7, 8 }, *tcg = &tcg_helpers;
static const char *helper_names[] = { "", "helper_ldb", "helper_ldw", "helper_ldl", "helper_ldq",
                                      "helper_stb", "helper_stw", "helper_stl", "helper_stq" };

static unsigned int tlb_table_n_0[] = { TLB_TABLE_OFFSET_0, TLB_TABLE_OFFSET_1, TLB_TABLE_OFFSET_2 };
static unsigned int tlb_entry_addr_read = TLB_ENTRY_ADDR_READ, tlb_entry_addr_write = TLB_ENTRY_ADDR_WRITE,
                    tlb_entry_addend = TLB_ENTRY_ADDEND;
static bool multiple_cpus;

static void tcg_out32(TCGContext *s, uint32_t v)
{
    memcpy(s->code_ptr, &v, 4);
    s->code_ptr += 4;
}
static inline int ctz64(uint64_t v)
{
    return v ? __builtin_ctzll(v) : 64;
}
static inline bool tcg_context_are_multiple_cpus_registered(void)
{
    return multiple_cpus;
}
static inline void tcg_out_calli(TCGContext *s, tcg_target_ulong addr)
{
    tcg_out32(s, 0xd4200000 | (addr << 5));
}
static inline void tcg_out_movi(TCGContext *s, TCGType type, TCGReg ret, tcg_target_long arg);
static const int SHIFT_LSL = 0;
static const int MB_SY = 0b1111;

#include "emitters.inc"

static FILE *asm_file;
static uint8_t code[1024];
static TCGContext ctx;

//  x0: guest address, x1: env, x2: value to store. The address is passed in x10, the value in x11, loads go to x9.
static void emit(const char *name)
{
    fprintf(asm_file,
            ".globl " SYMBOL_PREFIX "%s\n.p2align 2\n" SYMBOL_PREFIX "%s:\n  stp x27, x28, [sp, #-32]!\n  str x30, [sp, #16]\n  mov x27, x1\n  mov x10, x0\n"
            "  mov x11, x2\n  mov x9, #0\n",
            name, name);
    for(uint8_t *p = code; p < ctx.code_ptr; p += 4) {
        uint32_t v;
        memcpy(&v, p, 4);
        if((v & 0xffe0001f) == 0xd4200000) {
            fprintf(asm_file, "  bl " SYMBOL_PREFIX "%s\n", helper_names[(v >> 5) & 0xffff]);
        } else {
            fprintf(asm_file, "  .inst 0x%08x\n", v);
        }
    }
    fprintf(asm_file, "  mov x0, x9\n  ldr x30, [sp, #16]\n  ldp x27, x28, [sp], #32\n  ret\n");
}

int main(void)
{
    asm_file = fopen("tlb_cases.s", "w");
    char name[64];
    //  variant 0: TLB used; 1: TLB not used; 2: stores have to call the helper because of other cores
    for(int variant = 0; variant < 3; variant++) {
        ctx.use_tlb = variant != 1;
        ctx.stores_cancel_reservations = variant == 2;
        multiple_cpus = variant == 2;
        for(int mem_index = 0; mem_index < 3; mem_index++) {
            for(int bits = 8; bits <= 64; bits *= 2) {
                for(int sign = 0; sign < 2; sign++) {
                    ctx.code_ptr = code;
                    tcg_out_qemu_ld(&ctx, bits, sign, 9, 10, mem_index);
                    snprintf(name, sizeof(name), "ld_v%d_m%d_%d_%d", variant, mem_index, bits, sign);
                    emit(name);
                }
                ctx.code_ptr = code;
                tcg_out_qemu_st(&ctx, bits, 11, 10, mem_index);
                snprintf(name, sizeof(name), "st_v%d_m%d_%d", variant, mem_index, bits);
                emit(name);
            }
        }
    }
    fclose(asm_file);
    return 0;
}
