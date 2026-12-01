//
// Copyright (c) 2026 Antmicro
//
// This file is licensed under the MIT License.
// Full license text is available in 'licenses/MIT.txt'.
//
// Layout of the CPU state used by the TLB lookup test, shared by the generator and the runner.
// The three MMU modes sit at offsets that exercise the three ways the lookup adds the offset of the table:
// in the load instruction, with one extra ADD, and through the temporary register.
#ifndef TLB_LAYOUT_H
#define TLB_LAYOUT_H

#define TARGET_PAGE_BITS   12
#define CPU_TLB_BITS       8
#define CPU_TLB_SIZE       (1 << CPU_TLB_BITS)
#define CPU_TLB_ENTRY_BITS 5

#define TLB_TABLE_OFFSET_0 0x7c0
#define TLB_TABLE_OFFSET_1 0x27c0
#define TLB_TABLE_OFFSET_2 0x10047c0
#define CPU_STATE_SIZE     (TLB_TABLE_OFFSET_2 + (CPU_TLB_SIZE << CPU_TLB_ENTRY_BITS))

#define TLB_ENTRY_ADDR_READ  0
#define TLB_ENTRY_ADDR_WRITE (TARGET_LONG_BITS / 8)
#define TLB_ENTRY_ADDEND     (TARGET_LONG_BITS == 32 ? 16 : 24)

#endif
