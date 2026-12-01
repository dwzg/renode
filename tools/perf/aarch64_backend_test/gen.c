//
// Copyright (c) 2026 Antmicro
//
// This file is licensed under the MIT License.
// Full license text is available in 'licenses/MIT.txt'.
//
// Test of the instruction emitters of tlib's aarch64 TCG backend. This program calls the emitters (extracted
// from tcg-target.c into emitters.inc) and writes cases.s, with one function per test case that runs the emitted
// instructions, and cases.inc with the inputs and the expected results. run.c executes them (on an arm64 host).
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

typedef struct {
    uint8_t *code_ptr;
} TCGContext;
typedef int TCGReg;
typedef int TCGType;
typedef long tcg_target_long;
typedef unsigned long tcg_target_ulong;
enum { TCG_TYPE_I32, TCG_TYPE_I64, TCG_TYPE_PTR = TCG_TYPE_I64 };
#define TCG_TMP_REG 28
#define TCG_REG_RZR 31
#define tcg_abortf(...)     abort()
#define tlib_abortf(...)    abort()
#define tlib_assert(x)      do { if(!(x)) abort(); } while(0)

static void tcg_out32(TCGContext *s, uint32_t v)
{
    memcpy(s->code_ptr, &v, 4);
    s->code_ptr += 4;
}
static inline int ctz64(uint64_t v)
{
    return v ? __builtin_ctzll(v) : 64;
}
static inline void tcg_out_movi(TCGContext *s, TCGType type, TCGReg ret, tcg_target_long arg);
static const int SHIFT_LSL = 0;

#include "emitters.inc"

//  Registers used by the generated functions: x9 result, x10 first input, x11 second input/base
enum { RES = 9, IN = 10, BASE = 11 };

static FILE *asm_file, *inc_file;
static int case_count;
static uint8_t code[256];
static TCGContext ctx;

static void begin(void)
{
    ctx.code_ptr = code;
}

//  kind: 0 = compare x9 with `expected`, 1 = store: compare `size` bytes at buffer + offset with `expected`
static void end(const char *what, const char *suffix, uint64_t in, int kind, int64_t offset, int size, uint64_t expected)
{
    fprintf(asm_file, ".globl " SYMBOL_PREFIX "case%d\n.p2align 2\n" SYMBOL_PREFIX "case%d:\n  stp x28, x30, [sp, #-16]!\n  mov x10, x0\n  mov x11, x1\n  mov x9, x2\n", case_count,
            case_count);
    for(uint8_t *p = code; p < ctx.code_ptr; p += 4) {
        uint32_t v;
        memcpy(&v, p, 4);
        fprintf(asm_file, "  .inst 0x%08x\n", v);
    }
    fprintf(asm_file, "%s  mov x0, x9\n  ldp x28, x30, [sp], #16\n  ret\n", suffix);
    fprintf(inc_file, "{ case%d, \"%s\", 0x%llxULL, %d, (long long)0x%llxULL, %d, 0x%llxULL, %d },\n", case_count, what, (unsigned long long)in, kind,
            (unsigned long long)offset, size, (unsigned long long)expected, (int)(ctx.code_ptr - code) / 4);
    case_count++;
}

static uint64_t rnd_state = 0x9e3779b97f4a7c15ULL;
static uint64_t rnd(void)
{
    rnd_state ^= rnd_state << 13;
    rnd_state ^= rnd_state >> 7;
    rnd_state ^= rnd_state << 17;
    return rnd_state;
}

static uint64_t interesting[512];
static int interesting_count;

static void fill_interesting(void)
{
    uint64_t base[] = { 0, 1, 2, 3, 4, 7, 8, 0xff, 0x100, 0xfff, 0x1000, 0x1001, 0xffff, 0x10000, 0x12345, 0xfff000, 0xffffff, 0x1000000,
                        0x7fffffff, 0x80000000, 0xffffffff, 0x100000000, 0x1234567890abcdef, 0xffff0000ffff0000, 0x0000ffff00000000,
                        0x7fffffffffffffff, 0x8000000000000000, 0xfffffffffffff000, 0xffffffffff000000, 0x00ff00ff00ff00ff,
                        0xaaaaaaaaaaaaaaaa, 0x5555555555555555, 0xfffffffffffffffe, 0x0000fffffffffffe, 0xffff000000001234,
                        0xffffffff00000000, 0x00000000ffff1234, 0xffff1234ffffffff, 0x1234ffffffffffff, 0xffffffffffff1234 };
    for(unsigned i = 0; i < sizeof(base) / sizeof(base[0]); i++) {
        interesting[interesting_count++] = base[i];
        interesting[interesting_count++] = -base[i];
        interesting[interesting_count++] = ~base[i];
    }
    for(int i = 0; i < 64; i++) {
        interesting[interesting_count++] = 1ULL << i;
        interesting[interesting_count++] = (1ULL << i) - 1;
    }
    for(int i = 0; i < 100; i++) {
        interesting[interesting_count++] = rnd() >> (rnd() & 63);
    }
}

static uint64_t ror(uint64_t v, int r, int size)
{
    uint64_t mask = size == 64 ? UINT64_MAX : (1ULL << size) - 1;
    v &= mask;
    return r == 0 ? v : ((v >> r) | (v << (size - r))) & mask;
}

//  All values that AND/ORR/EOR can encode, built the way the architecture decodes them
static uint64_t logical[6000];
static int logical_count;
static void fill_logical(void)
{
    for(int size = 2; size <= 64; size *= 2) {
        for(int ones = 1; ones < size; ones++) {
            for(int r = 0; r < size; r++) {
                uint64_t element = ror((ones == 64 ? UINT64_MAX : (1ULL << ones) - 1), r, size);
                uint64_t v = 0;
                for(int i = 0; i < 64; i += size) {
                    v |= element << i;
                }
                logical[logical_count++] = v;
            }
        }
    }
}

int main(void)
{
    asm_file = fopen("cases.s", "w");
    inc_file = fopen("cases.inc", "w");
    fill_interesting();
    fill_logical();
    char what[128];

    //  movi
    for(int i = 0; i < interesting_count; i++) {
        uint64_t v = interesting[i];
        begin();
        tcg_out_movi(&ctx, TCG_TYPE_I64, RES, v);
        end("movi", "", 0, 0, 0, 0, v);
        begin();
        tcg_out_movi32(&ctx, RES, v);
        end("movi32", "", 0, 0, 0, 0, (uint32_t)v);
    }

    //  shifts by an immediate
    for(int bits = 32; bits <= 64; bits += 32) {
        for(int shift = 0; shift < 70; shift++) {
            for(int k = 0; k < 3; k++) {
                uint64_t in = k == 0 ? 0x8123456789abcdefULL : rnd();
                int sh = shift & (bits - 1);
                uint64_t lsl, lsr, asr;
                if(bits == 32) {
                    lsl = (uint32_t)((uint32_t)in << sh);
                    lsr = (uint32_t)in >> sh;
                    asr = (uint32_t)((int32_t)in >> sh);
                } else {
                    lsl = in << sh;
                    lsr = in >> sh;
                    asr = (uint64_t)((int64_t)in >> sh);
                }
                snprintf(what, sizeof(what), "lsl%d #%d", bits, shift);
                begin();
                tcg_out_lsl_imm(&ctx, bits, RES, IN, shift);
                end(what, "", in, 0, 0, 0, lsl);
                snprintf(what, sizeof(what), "lsr%d #%d", bits, shift);
                begin();
                tcg_out_lsr_imm(&ctx, bits, RES, IN, shift);
                end(what, "", in, 0, 0, 0, lsr);
                snprintf(what, sizeof(what), "asr%d #%d", bits, shift);
                begin();
                tcg_out_asr_imm(&ctx, bits, RES, IN, shift);
                end(what, "", in, 0, 0, 0, asr);
            }
        }
    }

    //  add, sub, compare and the logical operations with an immediate
    static const char *conds[] = { "eq", "ne", "lt", "ge", "le", "gt", "lo", "hs", "ls", "hi" };
    for(int bits = 32; bits <= 64; bits += 32) {
        for(int i = 0; i < interesting_count + logical_count; i++) {
            bool is_logical = i >= interesting_count;
            uint64_t imm = is_logical ? logical[i - interesting_count] : interesting[i];
            //  an input close to the immediate exercises the flags, a random one the rest
            for(int k = 0; k < (is_logical ? 1 : 4); k++) {
                uint64_t in = k == 0 ? rnd() : imm + (k - 2);
                uint64_t m = bits == 32 ? 0xffffffffULL : UINT64_MAX;
                if(!is_logical) {
                    snprintf(what, sizeof(what), "add%d", bits);
                    begin();
                    tcg_out_add_imm(&ctx, bits, RES, IN, imm);
                    end(what, "", in, 0, (int64_t)imm, 0, (in + imm) & m);
                    snprintf(what, sizeof(what), "sub%d", bits);
                    begin();
                    tcg_out_sub_imm(&ctx, bits, RES, IN, imm);
                    end(what, "", in, 0, (int64_t)imm, 0, (in - imm) & m);
                    for(int c = 0; c < 10; c++) {
                        bool r;
                        int64_t sa = bits == 32 ? (int64_t)(int32_t)in : (int64_t)in, sb = bits == 32 ? (int64_t)(int32_t)imm : (int64_t)imm;
                        uint64_t ua = in & m, ub = imm & m;
                        switch(c) {
                            case 0: r = ua == ub; break;
                            case 1: r = ua != ub; break;
                            case 2: r = sa < sb; break;
                            case 3: r = sa >= sb; break;
                            case 4: r = sa <= sb; break;
                            case 5: r = sa > sb; break;
                            case 6: r = ua < ub; break;
                            case 7: r = ua >= ub; break;
                            case 8: r = ua <= ub; break;
                            default: r = ua > ub; break;
                        }
                        char suffix[64];
                        snprintf(suffix, sizeof(suffix), "  cset x9, %s\n", conds[c]);
                        snprintf(what, sizeof(what), "cmp%d %s", bits, conds[c]);
                        begin();
                        tcg_out_cmpi(&ctx, bits, IN, imm);
                        end(what, suffix, in, 0, (int64_t)imm, 0, r);
                    }
                }
                snprintf(what, sizeof(what), "and%d", bits);
                begin();
                tcg_out_and_imm(&ctx, bits, RES, IN, imm);
                end(what, "", in, 0, (int64_t)imm, 0, (in & imm) & m);
                snprintf(what, sizeof(what), "or%d", bits);
                begin();
                tcg_out_or_imm(&ctx, bits, RES, IN, imm);
                end(what, "", in, 0, (int64_t)imm, 0, (in | imm) & m);
                snprintf(what, sizeof(what), "xor%d", bits);
                begin();
                tcg_out_xor_imm(&ctx, bits, RES, IN, imm);
                end(what, "", in, 0, (int64_t)imm, 0, (in ^ imm) & m);
            }
        }
    }

    //  loads and stores; the base register points into the middle of a buffer that holds a known pattern
    static const int64_t offsets[] = { 0,    1,    2,    3,     4,     7,     8,     12,    16,    255,   256,   257,  264,
                                       1000, 4092, 4095, 4096,  8190,  8191,  8192,  16380, 16384, 16388, 32760, 32764, 32768,
                                       32776, 40000, 65536, 100000, -1,   -2,   -4,    -8,    -255,  -256,  -257,  -264,  -4096, -100000 };
    for(int bits = 8; bits <= 64; bits *= 2) {
        for(unsigned i = 0; i < sizeof(offsets) / sizeof(offsets[0]); i++) {
            for(int sign = 0; sign < 2; sign++) {
                snprintf(what, sizeof(what), "ld%d%s", bits, sign ? "s" : "u");
                begin();
                tcg_out_ld_offset(&ctx, bits, sign, RES, BASE, offsets[i]);
                end(what, "", 0, 2 + sign, offsets[i], bits / 8, 0);
            }
            snprintf(what, sizeof(what), "st%d", bits);
            begin();
            tcg_out_st_offset(&ctx, bits, IN, BASE, offsets[i]);
            end(what, "", rnd(), 1, offsets[i], bits / 8, 0);
        }
    }
    fclose(asm_file);
    fclose(inc_file);
    fprintf(stderr, "%d cases\n", case_count);
    return 0;
}
