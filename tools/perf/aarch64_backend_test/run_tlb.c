//
// Copyright (c) 2026 Antmicro
//
// This file is licensed under the MIT License.
// Full license text is available in 'licenses/MIT.txt'.
//
// Calls the guest memory accesses emitted by gen_tlb.c with a fake CPU state and checks, for TLB hits and misses,
// what was read or written and whether the helper was called.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tlb_layout.h"

#if TARGET_LONG_BITS == 32
typedef uint32_t target_ulong;
#else
typedef uint64_t target_ulong;
#endif

typedef struct {
    target_ulong addr_read;
    target_ulong addr_write;
    target_ulong addr_code;
    uintptr_t addend;
    uint8_t padding[(1 << CPU_TLB_ENTRY_BITS) - (TARGET_LONG_BITS == 32 ? 24 : 32)];
} CPUTLBEntry;
_Static_assert(sizeof(CPUTLBEntry) == 1 << CPU_TLB_ENTRY_BITS, "size of the TLB entry");
_Static_assert(__builtin_offsetof(CPUTLBEntry, addr_write) == TLB_ENTRY_ADDR_WRITE, "offset of addr_write");
_Static_assert(__builtin_offsetof(CPUTLBEntry, addend) == TLB_ENTRY_ADDEND, "offset of addend");

static uint8_t *env;
static const unsigned table_offsets[] = { TLB_TABLE_OFFSET_0, TLB_TABLE_OFFSET_1, TLB_TABLE_OFFSET_2 };

//  What the helpers saw
static int helper_calls, helper_bits, helper_mem_index;
static bool helper_is_store;
static uint64_t helper_address, helper_value;
#define HELPER_RESULT 0x8fedcba987654391ULL

#define LD_HELPER(name, bits, type)               \
    type name(target_ulong address, int mem_index) \
    {                                             \
        helper_calls++;                           \
        helper_bits = bits;                       \
        helper_is_store = false;                  \
        helper_address = address;                 \
        helper_mem_index = mem_index;             \
        return (type)HELPER_RESULT;               \
    }
#define ST_HELPER(name, bits, type)                            \
    void name(target_ulong address, type value, int mem_index) \
    {                                                          \
        helper_calls++;                                        \
        helper_bits = bits;                                    \
        helper_is_store = true;                                \
        helper_address = address;                              \
        helper_value = value;                                  \
        helper_mem_index = mem_index;                          \
    }
LD_HELPER(helper_ldb, 8, uint8_t)
LD_HELPER(helper_ldw, 16, uint16_t)
LD_HELPER(helper_ldl, 32, uint32_t)
LD_HELPER(helper_ldq, 64, uint64_t)
ST_HELPER(helper_stb, 8, uint8_t)
ST_HELPER(helper_stw, 16, uint16_t)
ST_HELPER(helper_stl, 32, uint32_t)
ST_HELPER(helper_stq, 64, uint64_t)

typedef uint64_t (*access_fn)(uint64_t address, uint8_t *env, uint64_t value);
#define DECLARE_SIZE(v, m, bits)                             \
    uint64_t ld_v##v##_m##m##_##bits##_0(uint64_t, uint8_t *, uint64_t); \
    uint64_t ld_v##v##_m##m##_##bits##_1(uint64_t, uint8_t *, uint64_t); \
    uint64_t st_v##v##_m##m##_##bits(uint64_t, uint8_t *, uint64_t);
#define DECLARE_MODE(v, m) DECLARE_SIZE(v, m, 8) DECLARE_SIZE(v, m, 16) DECLARE_SIZE(v, m, 32) DECLARE_SIZE(v, m, 64)
#define DECLARE_VARIANT(v) DECLARE_MODE(v, 0) DECLARE_MODE(v, 1) DECLARE_MODE(v, 2)
DECLARE_VARIANT(0) DECLARE_VARIANT(1) DECLARE_VARIANT(2)
#define ENTRY_SIZE(v, m, bits) { ld_v##v##_m##m##_##bits##_0, ld_v##v##_m##m##_##bits##_1, st_v##v##_m##m##_##bits }
#define ENTRY_MODE(v, m)       { ENTRY_SIZE(v, m, 8), ENTRY_SIZE(v, m, 16), ENTRY_SIZE(v, m, 32), ENTRY_SIZE(v, m, 64) }
#define ENTRY_VARIANT(v)       { ENTRY_MODE(v, 0), ENTRY_MODE(v, 1), ENTRY_MODE(v, 2) }
//  [variant][mem_index][log2(bytes)][unsigned load, signed load, store]
static const access_fn functions[3][3][4][3] = { ENTRY_VARIANT(0), ENTRY_VARIANT(1), ENTRY_VARIANT(2) };

#define RAM_PAGES 3
static uint8_t ram[RAM_PAGES << TARGET_PAGE_BITS], ram_before[RAM_PAGES << TARGET_PAGE_BITS];

static uint64_t from_guest_order(const uint8_t *p, int bytes)
{
    uint64_t v = 0;
    for(int i = 0; i < bytes; i++) {
#ifdef TARGET_WORDS_BIGENDIAN
        v = (v << 8) | p[i];
#else
        v |= (uint64_t)p[i] << (8 * i);
#endif
    }
    return v;
}

static uint64_t sign_extend(uint64_t v, int bits)
{
    return bits == 64 ? v : (uint64_t)(((int64_t)(v << (64 - bits))) >> (64 - bits));
}

static int failures, checks;
static void check(bool ok, const char *what, int variant, int mem_index, int bits, int op, uint64_t address, int scenario)
{
    checks++;
    if(!ok) {
        failures++;
        if(failures <= 30) {
            printf("FAILED %s: variant %d mode %d %d bits op %d address 0x%llx scenario %d\n", what, variant, mem_index, bits, op,
                   (unsigned long long)address, scenario);
        }
    }
}

int main(void)
{
    env = calloc(1, CPU_STATE_SIZE);
    for(unsigned i = 0; i < sizeof(ram); i++) {
        ram[i] = (uint8_t)(i * 167 + (i >> 8) * 13 + 0x85);
    }
    //  The page in the middle of the buffer is the one the TLB maps, so accesses next to it would be noticed
    const target_ulong guest_page = (target_ulong)(TARGET_LONG_BITS == 32 ? 0x2004a000ULL : 0xffffffc01234a000ULL);
    uint8_t *host_page = ram + (1 << TARGET_PAGE_BITS);
    const int index = (guest_page >> TARGET_PAGE_BITS) & (CPU_TLB_SIZE - 1);
    static const int offsets[] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 0x10, 0x7fc, 0xff0, 0xff8, 0xff9, 0xffc, 0xffd, 0xffe, 0xfff };
    //  0: valid entry; 1: entry of another page; 2-5: flag bits set; 6: invalid entry;
    //  7: valid entry, garbage in the upper half of the address register (32-bit guests only);
    //  8-9: the remaining flag bits below the smallest page size (IO_MEM_EXECUTABLE_IO; TLB_ONE_SHOT once it is moved to bit 7)
    static const target_ulong flags[] = { 0, 0, 1 << 2, 1 << 3, 1 << 4, 1 << 5, 0, 0, 1 << 6, 1 << 7 };

    for(int variant = 0; variant < 3; variant++) {
        for(int mem_index = 0; mem_index < 3; mem_index++) {
            for(int scenario = 0; scenario < 10; scenario++) {
                if(scenario == 7 && TARGET_LONG_BITS != 32) {
                    continue;
                }
                memset(env, 0xff, CPU_STATE_SIZE);
                CPUTLBEntry *entry = (CPUTLBEntry *)(env + table_offsets[mem_index]) + index;
                target_ulong tag = (scenario == 1 ? guest_page + (CPU_TLB_SIZE << TARGET_PAGE_BITS) : guest_page) | flags[scenario];
                if(scenario != 6) {
                    entry->addr_read = entry->addr_write = tag;
                    entry->addend = (uintptr_t)host_page - guest_page;
                }
                bool entry_matches = scenario == 0 || scenario == 7;

                for(int size = 0; size < 4; size++) {
                    int bytes = 1 << size, bits = 8 * bytes;
                    for(unsigned o = 0; o < sizeof(offsets) / sizeof(offsets[0]); o++) {
                        target_ulong address = guest_page + offsets[o];
                        uint64_t address_reg = scenario == 7 ? address | 0xabcdef0100000000ULL : address;
                        bool aligned = (offsets[o] & (bytes - 1)) == 0;
                        for(int op = 0; op < 3; op++) {
                            bool is_store = op == 2;
                            bool hit = entry_matches && aligned && variant != 1 && !(variant == 2 && is_store);
                            uint64_t value = 0x1122334455667788ULL * (o + 3) + size;
                            memcpy(ram_before, ram, sizeof(ram));
                            helper_calls = 0;
                            uint64_t result = functions[variant][mem_index][size][op](address_reg, env, value);

                            check(helper_calls == (hit ? 0 : 1), "helper calls", variant, mem_index, bits, op, address, scenario);
                            if(!hit && helper_calls == 1) {
                                check(helper_bits == bits && helper_is_store == is_store && helper_address == address &&
                                          helper_mem_index == mem_index,
                                      "helper arguments", variant, mem_index, bits, op, address, scenario);
                            }
                            if(is_store) {
                                if(hit) {
                                    check(from_guest_order(host_page + offsets[o], bytes) ==
                                              (bits == 64 ? value : value & ((1ULL << bits) - 1)),
                                          "stored value", variant, mem_index, bits, op, address, scenario);
                                    //  nothing but the bytes of the access may have changed
                                    memcpy(ram_before + (1 << TARGET_PAGE_BITS) + offsets[o], host_page + offsets[o], bytes);
                                } else if(helper_calls == 1) {
                                    check((bits == 64 ? helper_value : helper_value & ((1ULL << bits) - 1)) ==
                                              (bits == 64 ? value : value & ((1ULL << bits) - 1)),
                                          "value passed to the helper", variant, mem_index, bits, op, address, scenario);
                                }
                            } else {
                                uint64_t expected = hit ? from_guest_order(host_page + offsets[o], bytes)
                                                        : (bits == 64 ? HELPER_RESULT : HELPER_RESULT & ((1ULL << bits) - 1));
                                if(op == 1) {
                                    expected = sign_extend(expected, bits);
                                    check(result == expected, "loaded value", variant, mem_index, bits, op, address, scenario);
                                } else {
                                    //  the upper bits of what the helper returns in a register aren't defined
                                    uint64_t mask = hit || bits == 64 ? UINT64_MAX : (1ULL << bits) - 1;
                                    check((result & mask) == (expected & mask), "loaded value", variant, mem_index, bits, op, address,
                                          scenario);
                                }
                            }
                            check(memcmp(ram, ram_before, sizeof(ram)) == 0, "memory outside of the access", variant, mem_index, bits,
                                  op, address, scenario);
                            memcpy(ram, ram_before, sizeof(ram));
                            for(unsigned i = 0; i < sizeof(ram); i++) {
                                ram[i] = (uint8_t)(i * 167 + (i >> 8) * 13 + 0x85);
                            }
                        }
                    }
                }
            }
        }
    }
    printf("TLB lookup, %d-bit %s-endian guest: %d checks, %d failed\n", TARGET_LONG_BITS,
#ifdef TARGET_WORDS_BIGENDIAN
           "big",
#else
           "little",
#endif
           checks, failures);
    return failures != 0;
}
