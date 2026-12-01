# Proposal 4 (tlib): PMU counting helper is called for every block even with the PMU disabled

Branch: `dwzg/tlib` `topic/arm-pmu-block-header` (based on `master` c9eea673). Commit messages need the issue number.

## Issue

**Title:** arm: `helper_pmu_count_instructions_cycles` is called for every executed block on cores with PMU counters

`gen_block_header_arch_action` (32-bit ARM, non-M) branches over the PMU helper when `pmu.counters_enabled` is false,
but loads it with `tcg_gen_ld_i32` although it is a `bool` followed by `uint16_t counters_number`. The 32-bit load
includes `counters_number`, which is non-zero on cores with PMU counters, so the helper is called for every executed
block even when the guest never enables the PMU. The helper then returns at once. On a Cortex-A9 CPU-bound workload
this helper was ~6 % of the CPU thread with the PMU disabled.

## PR description

**Title:** arm: call the PMU counting helper only when it has something to do

1. Load `counters_enabled` as a byte and also skip the call when no overflow interrupt is enabled (the helper returns
   immediately then; the counters are calculated lazily).
2. In the helper, avoid the floating-point conversion and the two 64-bit divisions per block in the common case of one
   cycle per instruction and no cycle divisor (same results).

**Results** (Cortex-A9 bare-metal, branchy CPU-bound code with many short blocks, Apple M1, macOS; capacity, n=6):

| PMU configured by the guest | before | after | |
|---|---|---|---|
| not enabled | 1.90 ± 0.17 | 2.23 ± 0.11 | +17.6 % |
| counters enabled, no overflow interrupts | 1.94 ± 0.13 | 2.22 ± 0.01 | +14.6 % |
| counters and overflow interrupts enabled | 1.80 ± 0.03 | 1.92 ± 0.03 | +6.6 % |

**On `master`** (all proposals applied, no option enabled; n=6, steady state): PMU not enabled 1.92 ± 0.11 →
2.18 ± 0.09 (1.14×), counters enabled 1.90 ± 0.11 → 2.08 ± 0.06 (1.10×), counters and overflow interrupts
1.75 ± 0.02 → 1.81 ± 0.00 (1.04×).

**Testing:** `tests/unit-tests/arm-performance-monitoring-unit.robot` (17/17); bit-identical results for all three
configurations; Zedboard Linux bit-identical.
