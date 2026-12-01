# Proposal 8 (tlib): shorter code and an inline TLB lookup from the aarch64 host backend

Branch: `dwzg/tlib` `topic/aarch64-host-codegen` (7 commits, based on `master` c9eea673, independent of the other
topics; only `tcg/aarch64/tcg-target.c`, plus one flag in `tcg/tcg.[ch]` set from `atomic.c`). The commit messages
need the issue number.

This only affects **arm64 hosts** (Apple Silicon, arm64 Linux). Nothing changes on x86-64 hosts.

## Issue

**Title:** The aarch64 TCG backend emits 4–5 instructions where one would do and calls a helper for every guest memory access

`tcg/aarch64/tcg-target.c` still has the shape of the first version ("all disabled for mvp version"):

- `tcg_out_movi` always emits MOVZ + 3 × MOVK, also for 0 or 1.
- `tcg_out_ld`/`tcg_out_st` (and the `*_offset` variants) load the offset into the temporary register with those
  four instructions and use a register-offset access. This is the path of every guest register that is read from
  or written back to the CPU state: 5 instructions instead of 1. The comment says "for offsets that fit in 9-bits
  this could be one instruction, future optimization work".
- Shifts, additions, subtractions, comparisons and logical operations with a constant go through the temporary
  register, and the operand constraints only allow registers (except for `brcond_i32`), so TCG puts every constant
  in a register of its own first.
- `tcg_out_qemu_ld`/`tcg_out_qemu_st` always call `__ld*_mmu`/`__st*_mmu`. There is no TLB lookup in the generated
  code, unlike in the i386 backend, so every guest load and store is a call of a C function, also when the address
  is in the TLB and backed by RAM. In profiles of Linux guests on an arm64 host the load and store helpers and
  what the store helper calls (`helper_mark_tbs_as_dirty`, the global memory lock) are 18 % of all samples for
  Zedboard and 7–8 % for HiFive Unleashed and a 4 × Cortex-A53 platform, not counting the generated instructions
  that set up each call.

## PR description

**Title:** tcg: Shorter code and an inline TLB lookup for aarch64 hosts

Seven commits, each one step:

1. **Shortest sequence for immediates**: MOVZ or MOVN for the first 16-bit chunk that differs from zeros/ones, MOVK
   only for the others that differ. `tcg_out_movi64` keeps its fixed length for the one user that depends on it
   (the far conditional branch in `tcg_out_goto_label`).
2. **Immediate offsets for loads and stores**: unsigned scaled 12-bit or signed unscaled 9-bit form when the offset
   fits (it does for the guest registers), register offset otherwise.
3. **Shifts by an immediate** as UBFM/SBFM aliases (the amount taken modulo the width, as the variable shifts did).
4. **ADD/SUB/CMP with a 12-bit immediate**, optionally shifted by 12; negative constants use the opposite
   instruction (same result, same flags).
5. **AND/ORR/EOR with a bitmask immediate.**
6. **Constants as operands** of add, sub, and, or, xor, the shifts, setcond and brcond_i64 (constraint `"ri"`), so
   the emitters of 3–5 are reached.
7. **Inline TLB lookup** for `qemu_ld*`/`qemu_st*`, following the i386 backend: compare the address with
   `addr_read`/`addr_write` of the TLB entry and access the host memory on a hit; call the helper as before on a
   miss, which includes unaligned and page-crossing accesses and entries with flag bits (MMIO, `TLB_NOTDIRTY`,
   `TLB_ONE_SHOT`, invalid). Skipped when `use_tlb` is off (memory access hooks, custom IDAU handler).

### Behaviour

Guest-visible behaviour on arm64 hosts is unchanged. Two points deserve a look:

- **What the store helper did besides storing.** On a TLB hit the helper is no longer called, so
  `mark_tbs_containing_pc_as_dirty` doesn't run for such stores. It only has an effect for pages that hold
  translated code of the CPU (`page_find` returns nothing otherwise, before the broadcast too), and those pages
  have `TLB_NOTDIRTY` set, miss, and reach the helper as before.
  For guests **without** `SUPPORTS_HST_ATOMICS` (the "old atomics", e.g. 32-bit Arm) `__inner_st` also calls
  `register_address_access`, which cancels the reservations *other* cores hold on the address. The i386 backend
  skips this on a TLB hit. To keep arm64 hosts exactly as they are, commit 7 adds a flag to the TCG context
  (set in `register_in_atomic_memory_state`) and stores keep calling the helper when it is set and several cores
  are registered; their loads use the inline lookup. **If you prefer the behaviour of x86-64 hosts, drop the
  flag** (one line in `tcg_qemu_st_uses_tlb`). I have no multi-core 32-bit Arm workload to say what it is worth;
  single-core machines and guests with the hash table of stores (RISC-V, AArch64) are not affected by it.
- **A flag bit that collides with the alignment check.** The lookup keeps the low bits of the address in the
  comparison so that unaligned accesses miss. Bit 2 of a TLB entry is `TLB_ONE_SHOT`, so for 8-byte accesses
  (mask `TARGET_PAGE_MASK | 7`) an address ≡ 4 (mod 8) compares equal to an entry *with that flag set*: a false
  hit that skips the helper and with it the re-check the flag exists for (sub-page MPU/PMP regions). Commit 7 tests
  the alignment of 8-byte accesses separately (TST + CCMP). **The i386 backend has this collision**
  (`tcg_out_tlb_load`: `TARGET_PAGE_MASK | ((1 << s_bits) - 1)`); I did not touch it, see the separate note below.

### Results

Upstream `master` with proposals 1–7 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd, n=6, builds
interleaved. Each column adds one or more commits to the previous one.

| Workload | before | 1: immediates | 2: load/store offsets | 3–6: immediate operands | 7: inline TLB lookup | total |
|---|---|---|---|---|---|---|
| Zedboard Linux, first 3 s | 0.560 ± 0.007 | 0.590 ± 0.014 | 0.629 ± 0.016 | 0.645 ± 0.013 | 0.808 ± 0.026 | **1.44×** |
| HiFive Unleashed Linux, first 3 s | 0.357 ± 0.021 | 0.367 ± 0.031 | 0.387 ± 0.026 ¹ | 0.397 ± 0.024 | 0.514 ± 0.039 | **1.44×** |
| 4 × Cortex-A53 Linux, coreboot + ATF + kernel, first 2 s | 0.369 ± 0.009 | 0.389 ± 0.018 | 0.415 ± 0.020 | 0.429 ± 0.033 | 0.484 ± 0.020 | 1.31× |
| nRF52840 + STM32H753 polling a UART, serial, 20 µs ² | 0.579 ± 0.007 | 0.585 ± 0.014 | 0.611 ± 0.013 | 0.603 ± 0.019 | 0.698 ± 0.013 | 1.21× |
| Cortex-M4, MPU reprogrammed on each context switch | 2.582 ± 0.012 | 2.738 ± 0.007 | 2.902 ± 0.010 | 2.924 ± 0.006 | 3.036 ± 0.009 | 1.18× |
| Cortex-A9 compute loop ³ | 2.19 | 2.37 | 2.62 | 2.66 | 2.66 | 1.21× |

¹ Five runs; the sixth gave 1.006, which I can't explain and did not reproduce (mean of all six 0.490 ± 0.254).
² With proposal 2 ("execute CPUs on the time source thread") enabled.
³ Medians of six runs: this workload has an occasional slow run (2.0–2.3) with and without the PR, which blurs
the means (2.12 ± 0.11, 2.31 ± 0.14, 2.62 ± 0.01, 2.60 ± 0.16, 2.50 ± 0.25).

Commits 3–6 on their own are worth +0.8 % on the Cortex-M workload (2.902 ± 0.010 → 2.924 ± 0.006) and +1.7 % on
the Cortex-A9 one; on the others the difference is within noise. Commits 3–5 are also what the lookup of commit 7
is emitted with.

### Testing

- `tools/perf/aarch64_backend_test` (in `dwzg/renode`, branch `topic/perf-benchmarks`; not part of the PR, as tlib
  has no place for host-side tests — tell me if you want it somewhere): extracts the emitter functions from
  `tcg-target.c`, calls them and **executes what they emit** on the host. 76 200 cases for immediates, shifts,
  add/sub/cmp (all conditions), logic (every encodable bitmask and others), loads and stores (all sizes, offsets
  on both sides of every encoding limit); 230 000 checks for the TLB lookup (hit, other page, each flag bit, invalid
  entry, every alignment, page end, three table offsets, 32- and 64-bit guests, little and big endian, TLB off,
  stores forced to the helper). Five deliberate encoding errors are all detected (three as wrong results, two as
  illegal instructions). It found the `TLB_ONE_SHOT` collision in my first version.
- Guest-visible results bit-identical to the build without the PR (UART output, executed instructions and PC of
  every CPU, SHA-256 of RAM at a fixed virtual time, fixed seed) for 14 configurations: BLE pair at 20 µs and 100 µs,
  single nRF52840s, nRF52840 + STM32H753, Cortex-M MPU and Cortex-A9 PMU workloads, Cortex-A53 SMP Linux, Zedboard
  Linux, HiFive Unleashed Linux, nRF52840 shell.
- Robot: 1189 tests (`tests/unit-tests/*.robot`, including `tb_overwrite`, `memory-invalidation`, `mpu`, `pmp`,
  `riscv-sum`, and the NRF52840, STM32F4_Discovery, Zedboard, ARMv8M, ARMv8M-TrustZone,
  ARMv8A-Linux, ARMv8R, ARMv8R-PMSA, HiFive_Unleashed, STM32H7 and nucleo_h753zi platform suites) on the build with
  all proposals: 1187 passed, 1 skipped, 1 failed (`Zedboard.Should Ping Over Vmnet Helper`, which needs a host
  helper and fails without the changes as well).

### Not done

- The barrier (`dmb`) after every guest store could be limited to machines with several cores, like `tcg_gen_mb`.
  No measurable gain on an M1 (+0.1–0.4 %, n=3), so I left it.
- Making the callee-saved registers R19–R26 available to the allocator (only R0–R15 are, all clobbered by calls):
  tried, no consistent gain (−0.8 % on the Cortex-M workload, within noise elsewhere), because globals are written
  back and evicted at every call and guest memory access anyway.
- Still disabled: the optional operations (`ext*`, `not`, `neg`, `andc`, `rot`, `deposit`, `movcond`, `bswap`,
  `div`), direct `BL` for helper calls, a direct branch to the epilogue in `exit_tb`.

## Separate note for upstream: `TLB_ONE_SHOT` and 8-byte accesses on x86-64 hosts

Not part of the PR. In `tcg/i386/tcg-target.c`, `tcg_out_tlb_load` masks the address with
`TARGET_PAGE_MASK | ((1 << s_bits) - 1)` and compares it with the TLB entry. For `s_bits == 3` the mask includes
bit 2, which is `TLB_ONE_SHOT` in the entry (`cpu-all.h`; the comment in `cpu-defs.h` still says bits 2..0 of an
entry are zero). An 8-byte access at an address whose offset is 4 (mod 8) therefore matches a one-shot entry of
the same page and uses the fast path, without the `tlb_fill` that one-shot entries are supposed to force on every
access. I have no x86-64 host to demonstrate it; on an arm64 host the equivalent code did it in the test above
(64-bit load at page + 4 with a one-shot entry: no helper call). A guest would need a 64-bit access (e.g. a VFP
`vldr`/`vstr` of a double, or a 64-bit guest) to a 4-mod-8 address in a page with a sub-page MPU/PMP region.
