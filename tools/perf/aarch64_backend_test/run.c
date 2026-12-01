//
// Copyright (c) 2026 Antmicro
//
// This file is licensed under the MIT License.
// Full license text is available in 'licenses/MIT.txt'.
//
// Runs the test cases written by gen.c and compares the results with the expected values.
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint64_t (*case_fn)(uint64_t in, uint8_t *base, uint64_t initial_result);
struct test_case {
    case_fn fn;
    const char *what;
    uint64_t in;
    int kind;  //  0: value, 1: store, 2: unsigned load, 3: signed load
    long long offset;
    int size;
    uint64_t expected;
    int instructions;
};

#define DECLARE(n) uint64_t n(uint64_t, uint8_t *, uint64_t);
#include "cases.decl"
static const struct test_case cases[] = {
#include "cases.inc"
};

#define HALF 131072
static uint8_t buffer[2 * HALF], reference[2 * HALF];

int main(void)
{
    int failed = 0, total = sizeof(cases) / sizeof(cases[0]);
    long instructions = 0;
    for(int i = 0; i < 2 * HALF; i++) {
        reference[i] = (uint8_t)(i * 131 + (i >> 8) * 7 + 0x80);
    }
    for(int i = 0; i < total; i++) {
        const struct test_case *c = &cases[i];
        memcpy(buffer, reference, sizeof(buffer));
        uint64_t got = c->fn(c->in, buffer + HALF, 0xdeadbeefcafef00dULL);
        uint64_t expected = c->expected;
        int ok;
        if(c->kind == 0) {
            ok = got == expected;
        } else if(c->kind == 1) {
            //  the store must have written exactly `size` bytes of the input at the offset
            memcpy(reference + HALF + c->offset, &c->in, c->size);
            ok = memcmp(buffer, reference, sizeof(buffer)) == 0;
            for(int k = 0; k < c->size; k++) {
                reference[HALF + c->offset + k] = (uint8_t)((HALF + c->offset + k) * 131 + ((HALF + c->offset + k) >> 8) * 7 + 0x80);
            }
            expected = c->in;
            got = 0;
            memcpy(&got, buffer + HALF + c->offset, c->size);
        } else {
            expected = 0;
            memcpy(&expected, reference + HALF + c->offset, c->size);
            if(c->kind == 3 && c->size < 8 && (expected >> (c->size * 8 - 1)) & 1) {
                expected |= UINT64_MAX << (c->size * 8);
            }
            ok = got == expected && memcmp(buffer, reference, sizeof(buffer)) == 0;
        }
        instructions += c->instructions;
        if(!ok) {
            failed++;
            if(failed <= 20) {
                printf("FAILED case %d: %s in=0x%llx imm/offset=%lld (0x%llx): got 0x%llx, expected 0x%llx\n", i, c->what,
                       (unsigned long long)c->in, c->offset, (unsigned long long)c->offset, (unsigned long long)got,
                       (unsigned long long)expected);
            }
        }
    }
    printf("%d cases, %d failed, %ld instructions emitted\n", total, failed, instructions);
    return failed != 0;
}
