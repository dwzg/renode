# Proposal 6 (tlib): no address translation in `helper_mark_tbs_as_dirty`

Branch: `dwzg/tlib` `topic/mark-tbs-dirty-walk` (1 commit, based on `master` c9eea673, independent of the other
topics). The commit message needs the issue number.

## Issue

**Title:** Every slow-path store walks the page tables / MPU regions in `helper_mark_tbs_as_dirty`

Every store that takes the slow path — every write to a peripheral, every store to a page with a sub-page MPU
region, every store after a TLB miss — ends in `mark_tbs_containing_pc_as_dirty` (`softmmu_template.h`). When
`get_page_addr_code` finds no code TLB entry for the written address, which is the normal case for peripherals and
data pages, `helper_mark_tbs_as_dirty` calls `cpu_get_phys_page_debug`: a complete translation of the address (page
table walk with `ldl_phys`/`ldq_phys`, or a scan of the MPU regions), only to find that the page has no translation
blocks.

The guard in front of it was meant to skip this,

```c
if((env->current_tb != 0) && (pc < env->current_tb->pc) && (pc >= (env->current_tb->pc + env->current_tb->size))) {
    //  we are not on the same mem page, the mapping just does not exist
    return;
}
```

but it cannot be true (an address is not both below the start and at or above the end of a block) since
36175b36 ("Fix the "same page" condition in the `helper_mark_tbs_as_dirty`", 2023); before that commit it returned
whenever a block was being executed. Writing `||` would restore the apparent intent, but it would also stop marking
blocks on pages whose code TLB entry is missing or differs (e.g. pages with `TLB_ONE_SHOT`, or not executable in the
current mode), so I did not change it and leave that to you.

Counted on `master`: 109 M such translations in the first 4 virtual seconds of the Zedboard Linux demo, 36 M in 2 s
of an STM32H753 polling a UART, 13 M in 3 s of HiFive Unleashed Linux. In a profile of the STM32H753 case
`cpu_get_phys_page_debug` is 14 % of the CPU thread.

## PR description

**Title:** exec: Use the TLB instead of translating the address when marking TBs as dirty

The store that calls `helper_mark_tbs_as_dirty` has just used a TLB entry for writing to the page. Its `iotlb`
entry gives the physical page the same way `get_page_addr_code` derives it for code (for RAM, ROM, MMIO and
executable IO memory). The address is translated with `cpu_get_phys_page_debug` only when there is no such entry
(e.g. the write itself flushed the TLB, or the store used another MMU index).

The set of blocks marked as dirty is unchanged. Checked with a temporary build that computed both values on every
call: 165 M calls (nRF52840 + STM32H753, Cortex-M4 with PMSAv7 sub-page regions, Cortex-A9 Zedboard Linux, RV64
HiFive Unleashed Linux, 4 × Cortex-A53 Linux), no difference; the TLB entry was missing in 0.2 M of them (after
writes to MPU registers), where the old path is taken.

**Results** (upstream `master` with the other proposals applied, Apple M1, macOS, capacity = virtual/wall,
mean ± sd):

| Workload | before | after | |
|---|---|---|---|
| Zedboard Linux, first 3 s (n=6) | 0.474 ± 0.001 | 0.570 ± 0.009 | 1.20× |
| Cortex-A53 SMP Linux, coreboot + ATF + kernel, first 2 s (n=4) | 0.314 ± 0.007 | 0.358 ± 0.006 | 1.14× |
| HiFive Unleashed Linux, first 3 s (n=6) | 0.306 ± 0.008 | 0.340 ± 0.015 | 1.11× |
| nRF52840 + STM32H753 polling a UART, serial, 20 µs (n=6) | 0.372 ± 0.004 | 0.437 ± 0.004 | 1.17× |
| Cortex-M4, MPU reprogrammed on each context switch, two variants (n=6) | 2.50 ± 0.01 / 2.71 ± 0.02 | 2.57 ± 0.01 / 2.78 ± 0.01 | 1.03× |
| Cortex-A9 compute loop, PMU off / on / with overflow IRQs (n=6) | 2.18 / 2.10 / 1.79 | 2.21 / 2.12 / 1.82 | +1–2 % (within noise) |
| nRF52840 Zephyr shell, idle (n=6) | 13.9 ± 0.6 | 13.1 ± 1.0 | within noise |

In an arm64 Linux VM on the same machine (n=6): Zedboard Linux and HiFive Unleashed Linux +15–17 % together with
proposal 7, which contributes little to them on macOS.

**These numbers are from an arm64 host, where they overstate what to expect elsewhere.** The aarch64 TCG backend
has no inline TLB lookup, so there *every* guest store calls the store helper and reaches
`helper_mark_tbs_as_dirty`; with the i386 backend only the slow-path stores do (peripherals, pages with translated
code, TLB misses). With proposal 8 applied (inline lookup for aarch64) the same build measures (n=6):

| Workload | proposals 1–5, 7–10 | + this PR | |
|---|---|---|---|
| nRF52840 + STM32H753 polling a UART, serial, 20 µs | 0.675 ± 0.018 | 0.704 ± 0.006 | 1.04× |
| Zedboard Linux, first 3 s | 0.839 ± 0.028 | 0.847 ± 0.005 | within noise |
| HiFive Unleashed Linux, first 3 s | 0.686 ± 0.062 | 0.698 ± 0.054 | within noise |

I expect an x86-64 host to look like this second table (not measured, I have none): a gain for guests that write
to peripherals a lot, little for the rest.

**Testing:** guest-visible results bit-identical to pristine `master` (UART output, executed instructions and PC
of every CPU, SHA-256 of RAM at a fixed virtual time, fixed seed) for 14 configurations: BLE pair at 20 µs and
100 µs, single nRF52840s, nRF52840 + STM32H753, Cortex-M MPU and Cortex-A9 PMU workloads, Cortex-A53 SMP Linux
(serial), Zedboard Linux, HiFive Unleashed Linux, nRF52840 shell. UnitTests.csproj (629 passed, 6 skipped) and Robot (1182 tests in
`tests/unit-tests` — including `tb_overwrite`, `memory-invalidation`, `mpu` — and the NRF52840, STM32F4_Discovery,
Zedboard, ARMv8M, ARMv8M-TrustZone, ARMv8A-Linux, ARMv8R, ARMv8R-PMSA, HiFive_Unleashed, STM32H7 and nucleo_h753zi
platform suites): all pass except `Zedboard.Should Ping Over Vmnet Helper`, which needs a host helper and fails
without the change as well.
