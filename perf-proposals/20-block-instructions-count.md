# Proposal 20 (tlib): count the instructions of a block when it is entered

Branch: `dwzg/tlib` `topic/block-instructions-count` (1 commit on top of `topic/block-preparation-helper`,
proposal 11, because both change `prepare_block_for_execution`). The commit message needs the issue number.
Host-independent (C only).

This changes what three fields of the CPU state mean (not what tlib reports), so it is the kind of change to
discuss in the issue before sending the PR.

## Issue

**Title:** Block header: half of the work per block is bookkeeping of three instruction counters

`helper_prepare_block_for_execution` runs at the start of every executed block. For guests that only compute it
is as expensive as the guest code: 15 % of all samples for a Cortex-M workload with many MPU writes and 24–25 %
for a Cortex-A9 compute loop (Linux arm64 host, `perf`, build with proposals 1–18).

Of its 27 instructions (aarch64, after proposal 11), about half keep three counters up to date:

```c
cpu->instructions_count_value += cpu->instructions_count_declaration;        // what the previous block declared
cpu->instructions_count_total_value += cpu->instructions_count_declaration;  // 64 bits
cpu->instructions_count_declaration = 0;
...
cpu->instructions_count_declaration = tb->icount;                            // what this block will execute
```

That is three loads and four stores per block, and each block reads what the previous one stored a few
instructions earlier.

## PR description

**Title:** Count the instructions of a block when it is entered

The header now adds the size of the block to `instructions_count_value` at once and stores it in
`instructions_count_declaration` as "counted, but not known to be executed yet":

```c
env->instructions_count_value = instructions_count + icount;   // already loaded for the limit check
env->instructions_count_declaration = icount;
```

The total is not updated per block any more. `instructions_count_total_base` (the former
`instructions_count_total_value`) holds the total less `instructions_count_value` and changes only where the
latter is reset (`tlib_execute`, `tlib_get_executed_instructions`).

Readers use two new inline functions, which return exactly what the fields held before:

| Before | Now |
|---|---|
| `cpu->instructions_count_value` | `cpu_get_instructions_count(cpu)` = `value - declaration` |
| `cpu->instructions_count_total_value` | `cpu_get_total_instructions_count(cpu)` = `total_base + value - declaration` |
| `cpu_sync_instructions_count` adds the declaration to both counters | it only clears the declaration |
| after `cpu_restore_state`: `value += executed` | `value += executed - declaration` |

The change is a substitution of variables (new `value` = old `value` + `declaration`), so every place can be
checked on its own: the PMU, the RISC-V `instret`/`cycle` CSRs, the profiler, `tlib_get_executed_instructions`
in the middle of a block (`SyncTime`), the code-fetch fault accounting of Arm, and the block-begin hook path,
where the count is still declared after the hook.

The helper goes from 27 to 23 instructions, from 9 to 6 loads and from 5 to 3 stores (aarch64, clang).

Saved states: the fields are in the serialized part of the CPU state, at the same offsets and with the same
sizes. Between two calls of `tlib_execute` (after `TlibGetExecutedInstructions`, which the CPU loop always calls)
`instructions_count_value` and the declaration are 0, and then `instructions_count_total_base` holds the same
number `instructions_count_total_value` did. So a state saved while the CPU is not executing means the same to
both versions. I did not test loading a state from an older build.

### Numbers

Apple M1, .NET 10, on the build with proposals 1–19, capacity (virtual seconds per wall second), n=8, builds
interleaved (`perf-results/h1-master-block-count.jsonl`):

| Workload | before | after |
|---|---|---|
| MPU-heavy Cortex-M (blocks of 1–3 instructions), mean ± sd | 6.256 ± 0.038 | **6.405 ± 0.021 (+2.4 %)** |
| Cortex-A9 compute, PMU off, median | 5.430 | **5.689 (+4.8 %)** |
| Cortex-A9 compute, PMU on, median | 5.270 | **5.527 (+4.9 %)** |
| nRF52840 + STM32H753 UART hub, n=6, mean ± sd | 0.889 ± 0.022 | 0.902 ± 0.012 |

For the two Cortex-A9 rows one run of eight in three of the four series was 15 % lower than all others (4.6
instead of 5.3–5.7; it happens with both builds), so the median is given; the means are 5.339 ± 0.280 → 5.671 ±
0.054 and 5.159 ± 0.249 → 5.425 ± 0.313. Two earlier series with n=5 gave +2.3 % and +2.9 % for the MPU workload
and +2.0 % and +4.2 % for Cortex-A9 with the PMU off.

Boots (first 3 s of Zedboard Linux and HiFive Unleashed Linux, first 2 s of Cortex-A53 Linux, n=6):
1.291 ± 0.006 → 1.278 ± 0.044, 0.703 ± 0.033 → 0.716 ± 0.022, 0.549 ± 0.025 → 0.559 ± 0.027: within noise.

x86-64: not measured (the host was not available). The change is in C code shared by all hosts.

### Testing

- **Guest-visible results bit-identical** to the build without the change (UART output, executed instructions
  and PC of every CPU, SHA-256 of RAM at a fixed virtual time, fixed seed) for the 14 configurations of
  proposal 8, on the M1. Three of them run with the Arm PMU on and one is RISC-V Linux, which reads the counter
  CSRs.
- **Existing tests of the counters**: `tests/unit-tests/instructions-counting.robot` (count at block end, after
  a watchpoint, an MMU fault, a UART access and WFI) and `arm-performance-monitoring-unit.robot` pass.
- **Robot**: the same 180 suites as for proposal 16, 1 429 tests. 4 fail: the 2 that belong to this host
  (`libgdiplus`, vmnet helper) and `VirtIO.Should Boot` / `VirtIO.Should Be Persistent`, where the terminal
  tester gave up during the boot while four suites ran in parallel. The VirtIO suite passes when run alone
  (4 of 4 runs). It had not failed in earlier full runs, so this should be watched in CI.
- The topic branch builds on its own; the measured build is `topic/integration`.

## Not proposed: generating the block header inline (a new TCG operation)

Tried on top of this change (`dev/header-op` in my tree, aarch64 backend only): a `block_header` operation that
the backend emits as about 20 instructions, with the helper called only in the unusual cases. Bit-identical on
the 14 configurations, but not a gain overall:

| Workload (Apple M1) | this proposal | plus the inline header |
|---|---|---|
| Cortex-A9 compute, PMU off | 5.676 ± 0.043 | 5.855 ± 0.025 (+3 %) |
| MPU-heavy Cortex-M | 6.437 ± 0.028 | 6.360 ± 0.050 (−1 %) |
| Zedboard Linux, first 3 s | 1.278 ± 0.044 | 1.228 ± 0.025 (−4 %) |

Every block becomes about 60 bytes larger (100 bytes in a first version), the translation cache fills sooner and
is flushed and regrown more often while a system boots; with a cache of 128 MiB from the start the boots are
within noise. The same was found when the header was written with ordinary TCG operations (proposal 11).
