# Proposal 12 (tlib): aarch64 host backend, part 2 — frame on the stack, direct branches and calls

Branch: `dwzg/tlib` `topic/aarch64-host-codegen-2` (3 commits **on top of proposal 8**, `topic/aarch64-host-codegen`;
only `tcg/aarch64/tcg-target.c`). The commit messages need the issue number.

This only affects **arm64 hosts**. It is what was left of proposal 8's "Not done" list and turned out to be
measurable.

## Issue

**Title:** aarch64 TCG backend: three instructions per spilled temporary, seven for `exit_tb`, four per helper call

Found by dumping the host code of translated blocks. A block with a single guest instruction (a conditional
branch of a Cortex-A9 guest) is 104–111 host instructions on `master` with proposals 1–10. Apart from the block
header (proposal 11):

- **The TCG frame is `temp_buf` in the CPU state**, at an offset (0x20c30 for a Cortex-A9) that no immediate
  addressing mode reaches, so each temporary that is written to or read from the frame costs `MOVZ` + `MOVK` + a
  register-offset access. Local temporaries are written there at the end of every basic block, and the Arm
  frontend has one for every conditional instruction. The i386 backend keeps the frame on the stack.
- **`exit_tb`** loads the return value (up to three instructions), the address of the epilogue (three) and
  branches indirectly, although the epilogue is in the same buffer.
- **Helper calls** load the address (three or four instructions) for `BLR`, also when a `BL` would reach.

## PR description

**Title:** tcg: Stack frame and direct branches and calls for aarch64 hosts

Three commits:

1. **TCG frame on the stack.** The prologue reserves `TCG_STATIC_CALL_ARGS_SIZE` + `CPU_TEMP_BUF_NLONGS` longs
   below the saved registers and `tcg_set_frame` points there, as in the i386 backend. A spill or reload is one
   instruction. `temp_buf` in the CPU state is no longer used by this backend (the 32-bit Arm backend still does).
2. **`exit_tb` branches to the epilogue** with `B`. The old sequence stays for a distance beyond ±128 MiB, which
   can only happen when the code buffer has its maximum size.
3. **`BL` for helper calls** when the helper is within ±128 MiB of the call. Whether it is depends on where the
   system maps the library and the buffer; on macOS it was in my runs (about 66 MiB apart).

**Results** (upstream `master` with proposals 1–11 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd,
n=6, builds interleaved; each column adds one commit):

| Workload | before | 1: stack frame | 2: `exit_tb` | 3: `BL` | total |
|---|---|---|---|---|---|
| Zedboard Linux, first 3 s | 0.908 ± 0.008 | 0.903 ± 0.031 | 0.903 ± 0.040 | 0.975 ± 0.036 | **1.07×** |
| Cortex-A9 compute loop, PMU off ¹ | 3.107 | 3.149 | 3.165 | 3.219 | 1.04× |
| Cortex-M4, MPU reprogrammed on each context switch | 3.262 ± 0.028 | 3.267 ± 0.013 | 3.290 ± 0.013 | 3.316 ± 0.011 | 1.02× |
| 4 × Cortex-A53 Linux, first 2 s | 0.497 ± 0.019 | 0.540 ± 0.024 | 0.518 ± 0.019 | 0.516 ± 0.008 | within noise |
| HiFive Unleashed Linux, first 3 s | 0.651 ± 0.087 | 0.685 ± 0.041 | 0.701 ± 0.048 | 0.691 ± 0.016 | within noise |

¹ Medians of six runs: this workload has an occasional slow run with and without the PR (means: 3.108 ± 0.013,
3.145 ± 0.026, 3.165 ± 0.005, 3.118 ± 0.251).

The steps are small: commit 1 is measurable on the Cortex-A9 loop (+1.3 %), commit 2 on the Cortex-M workload
(+0.7 %), commit 3 on Zedboard Linux (+8 %, many helper calls and much code being generated), the Cortex-A9
loop (+1.7 %) and the Cortex-M workload (+0.8 %).

**Testing:** see "Testing of proposals 11–13" in `PERFORMANCE.md` (bit-identical guest-visible results, the emitter
tests of proposal 8, Robot suites).

**Tried and not included:**

- **`not`, `neg`, `andc`, `orc`, `eqv`, the extensions and the rotations as single instructions** (they are "not
  implemented" stubs, so TCG expands them). Implemented and tested (10 320 executed emitter cases), but **not
  measurably faster**: Cortex-M workload 3.316 → 3.313, Cortex-A9 loop 3.219 → 3.228, and in a direct comparison
  on the two 64-bit Linux boots in serial execution (n=8) HiFive 0.608 ± 0.026 → 0.593 ± 0.015 and Cortex-A53
  0.503 ± 0.014 → 0.510 ± 0.016. I have the commit (`dev/aarch64-optional-ops`, not pushed) if you want it anyway.
- **Saving only R27, R28 and the link register in the prologue.** It looks safe because the allocatable registers
  are R0–R15, but operand constraints (`"r"`) are not limited to those, so generated code can use R16, R17, R19, …
  when the others are taken.
