# Proposal 10 (tlib): `save_globals` without a call per global

Branch: `dwzg/tlib` `topic/tcg-save-globals` (1 commit, based on `master` c9eea673, independent of the other
topics). The commit message needs the issue number.

Host-independent (generic TCG code); measured on an arm64 host only.

## Issue

**Title:** `temp_save` is up to 8 % of the samples while Linux guests boot

`save_globals` (`tcg/tcg.c`) runs when code is generated for every call of a helper, every guest memory access
(`TCG_OPF_CALL_CLOBBER`) and every end of a basic block. It calls `temp_save` for each global — about 70 for
RV64 (integer and floating-point registers), more than 50 for AArch64, about 20 for 32-bit Arm, going by the
`tcg_global_mem_new` calls — and most of them are in memory at that point (`TEMP_VAL_MEM`; there are far fewer host registers), for which
`temp_save` does nothing. The function is not inlined, so every guest memory access and helper call in the
translated code costs dozens of calls that only run into a `switch`.

In profiles of the first seconds of Linux guests on an arm64 host (code being translated all the time):
`temp_save` is 7.6 % of all samples for HiFive Unleashed, 5.3 % for a 4 × Cortex-A53 platform, 2.3 % for Zedboard.

## PR description

**Title:** tcg: Don't call temp_save for globals that are in memory already

`save_globals` checks `val_type` before the call. No change in the generated code.

**Results** (upstream `master` with proposals 1–8 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd,
n=6, measured from reset):

| Workload | before | after | |
|---|---|---|---|
| 4 × Cortex-A53 Linux, coreboot + ATF + kernel, first 2 s | 0.464 ± 0.018 | 0.518 ± 0.022 | 1.12× |
| Zedboard Linux, first 3 s | 0.835 ± 0.026 | 0.867 ± 0.035 | 1.04× |
| HiFive Unleashed Linux, first 3 s | 0.533 ± 0.025 | 0.540 ± 0.032 | within noise |

Two later builds with the same code for these Arm guests measured 0.521 ± 0.016 / 0.513 ± 0.024 (Cortex-A53) and
0.884 ± 0.016 / 0.876 ± 0.025 (Zedboard), so the "after" column is not a lucky run. ("before" includes a change to
the aarch64 backend that I dropped afterwards; it has no bearing on this commit.)

No effect at steady state, when nothing is translated (Cortex-M and Cortex-A9 compute workloads: within ± 0.3 %).

**Testing:** guest-visible results bit-identical to the build without the PR for the 14 configurations listed in
proposal 8; Robot: 1189 tests (`tests/unit-tests/*.robot`, including `tb_overwrite`, `memory-invalidation`, `mpu`, `pmp`,
  `riscv-sum`, and the NRF52840, STM32F4_Discovery, Zedboard, ARMv8M, ARMv8M-TrustZone,
  ARMv8A-Linux, ARMv8R, ARMv8R-PMSA, HiFive_Unleashed, STM32H7 and nucleo_h753zi platform suites) on the build with
  all proposals: 1187 passed, 1 skipped, 1 failed (`Zedboard.Should Ping Over Vmnet Helper`, which needs a host
  helper and fails without the changes as well).
