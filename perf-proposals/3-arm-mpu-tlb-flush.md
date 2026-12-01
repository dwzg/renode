# Proposal 3 (tlib): avoid needless TLB flushes on MPU writes

Branch: `dwzg/tlib` `topic/arm-mpu-tlb-flush` (based on `master` c9eea673). Commit messages need the issue number.

## Issue

**Title:** arm: every MPU register write flushes the whole TLB

Every write to a PMSAv7/PMSAv8 MPU register flushes the whole TLB and jump cache, including writes that only select
a region (RNR), writes of the value a register already has, and region writes while the MPU is disabled; RBAR writes
with the VALID bit flush twice. An RTOS that reprograms the MPU on every context switch (Zephyr userspace,
FreeRTOS-MPU) spends a large part of the time flushing and refilling the TLB (reported: 22 % in `tlb_flush`).

## PR description

**Title:** arm: flush the TLB on MPU writes only as far as the configuration changes

1. Don't flush on region number writes; on region base/attribute writes only when the value changes and (PMSAv7) the
   MPU is enabled — regions are not used for translation while it is disabled, and enabling it flushes. PMSAv8: no
   flush on RNR, flush on CTRL/RBAR/RLAR/MAIR only when the value changes.
2. PMSAv7: flush only the pages whose translation depends on the changed region (old and new range plus the page of the
   unaligned base address, as in `get_phys_addr_mpu`; regions above 64 pages still flush everything), and don't flush
   when disabling the MPU (every access is allowed then, so entries created with it enabled stay valid).

**Results** (synthetic RTOS-like workload on STM32F4 Discovery: 2 tasks with 4 private MPU regions each, ~4 000
context switches per virtual second; Apple M1, macOS; capacity, n=6):

| Variant | before | after | |
|---|---|---|---|
| Zephyr-style (disable MPU, RNR/RBAR/RASR, enable) | 2.18 ± 0.08 | 2.52 ± 0.03 | +15.6 % |
| FreeRTOS-MPU-style (RBAR with VALID + RASR) | 2.34 ± 0.03 | 2.74 ± 0.03 | +17.2 % |

**On `master`** (all proposals applied, no option enabled; n=6): Zephyr-style 2.12 ± 0.01 → 2.49 ± 0.01 (1.17×),
FreeRTOS-MPU-style 2.32 ± 0.01 → 2.70 ± 0.01 (1.16×).

**Testing:** `tests/unit-tests/mpu.robot`, `tests/platforms/ARMv8M.robot` (Zephyr protection, userspace,
mem_protect, stackprot, FPU sharing on Cortex-M4 and Cortex-M33); bit-identical UART output, instruction counts and
RAM for both variants.
