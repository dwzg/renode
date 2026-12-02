# Proposal 17 (tlib): a victim TLB for pages that share a TLB entry

Branches: `dwzg/tlib` `topic/victim-tlb` (1 commit on `master` c9eea673, independent of the other topics) and
`dwzg/renode` `topic/victim-tlb-test` (Robot test). Host-independent. The commit messages need the issue number.

One line depends on proposal 14 when both are applied: proposal 14 clears the TLB of the MMU modes of one domain
access set with its own `memset`, which has to clear the victim TLB of these modes as well (on `topic/integration`
this is the commit "arm: Flush the victim TLB of the unused domain access set too"). Whichever of the two is merged
second has to carry it.

## Issue

**Title:** Pages that share a TLB entry are translated again on every access (common for Cortex-M guests)

The software TLB has 256 entries per MMU mode (`CPU_TLB_BITS 8`) and is direct-mapped: a page can only be in the
entry selected by the low 8 bits of its page number. Two pages that are 256 pages apart evict each other. Code
that uses both in turn misses the TLB on every access and gets a complete new translation each time
(`tlb_fill` → `get_phys_addr` → `tlb_set_page`).

For Cortex-M guests this is easy to hit: pages are 1 KiB (`TARGET_PAGE_BITS 10`), so pages collide every 256 KiB,
and flash (0x0800_0000), RAM (0x2000_0000) and peripherals (0x4000_0000) all start at multiples of that. Any
peripheral register collides with the flash and RAM pages at the same offset.

Observed with the Zephyr `uart_passthrough` sample on an STM32H753 (the hub workload of proposal 7): the polling
loop reads a USART register at `0x40004400` and a literal at `0x08004438`. Counters added to tlib for the
measurement showed **1.3 million TLB refills per second of host time, alternating between exactly these two
addresses**, with 135 TLB flushes in total; each refill walks the 16 MPU regions. `cpu_handle_mmu_fault` alone was
4.3 % of all samples in the profile of that workload.

## PR description

**Title:** tlb: Add a victim TLB

A small victim TLB (8 entries per MMU mode, searched linearly) keeps the entries that were evicted from the TLB by
another page with the same index. QEMU has had the same since 2014 (`CPU_VTLB_SIZE`, `victim_tlb_hit`).

- `tlb_set_page` moves the entry it is about to overwrite to the victim TLB, if it is a valid entry of another
  page. It also removes an older entry of the new page from the victim TLB, so a page is never in both.
- The slow path of loads, stores and code fetches (`softmmu_template.h`) calls `victim_tlb_hit` before `tlb_fill`.
  On a hit the entry is exchanged with the one in the TLB and the access is retried.
- Everything that changes TLB entries does the same to the victim TLB: `tlb_flush`, `tlb_flush_masked`,
  `tlb_flush_page_masked`, and the dirty tracking of pages with code (`tlb_protect_code`, `tlb_set_dirty`).
- Entries with `TLB_ONE_SHOT` (pages protected only partly, which must be checked on every access) are never kept.
- A flag per MMU mode says whether the victim TLB has been used since the last flush; when not, neither the
  lookup nor the cleanup looks through it. Without this flag a workload that refills the TLB all the time (the
  MPU workload) was 0.8 % slower.

The generated code and the fast path do not change. Guest-visible behaviour does not change: an entry in the
victim TLB is a translation that would still be in the TLB had the other page not been touched, and it is dropped
by the same events.

### Numbers

Apple M1, .NET 10, on the build with proposals 1–16, capacity, mean ± sd, n=8, builds interleaved
(`perf-results/h1-master-victim-tlb.jsonl`):

| Workload | before | with the victim TLB |
|---|---|---|
| nRF52840 + STM32H753 UART hub, serial, 20 µs | 0.838 ± 0.022 | **0.889 ± 0.013 (+6 %)** |
| MPU-heavy Cortex-M, Zephyr-style | 6.137 ± 0.047 | 6.113 ± 0.041 |
| MPU-heavy Cortex-M, FreeRTOS-MPU-style | 7.831 ± 0.034 | 7.849 ± 0.036 |
| Zedboard Linux, first 3 s | 1.259 ± 0.044 | 1.247 ± 0.062 |

A first version without the "in use" flag, n=6: hub 0.833 ± 0.023 → 0.888 ± 0.016 (+7 %), Cortex-A9 compute
5.12 ± 0.41 → 5.40 ± 0.01, HiFive Unleashed Linux 0.783 ± 0.052 → 0.750 ± 0.058, Cortex-A53 boot 0.558 ± 0.035
→ 0.563 ± 0.023, nRF52840 shell 85.6 ± 6.3 → 85.8 ± 6.5: all within noise except the hub.

So: +6 % where the conflict exists, nothing measurable elsewhere. The gain is limited because each access still
goes through the slow path; it is the translation that is saved. Avoiding the conflict itself would need a
different index function or a larger TLB in the generated code, which costs every access; not proposed.

x86-64: not measured yet (the host was not available). The change is in C code shared by all hosts.

### Testing

- **New test** `tests/unit-tests/tlb-conflict.robot` (RISC-V, two pages with the same TLB index): a write to
  code through a translation that was evicted and brought back must be detected (the code is changed by a store
  on the fast path and executed again), and a page whose access was taken away with the PMP while its
  translation was evicted must fault. Both cases pass without the change and with it, and **both fail on a build
  in which the victim TLB is not flushed and not marked for pages with code** (a deliberately broken version,
  to check that the test can fail).
- **Guest-visible results bit-identical** to the build without the change for the 14 configurations of proposal
  8, with the default translation cache and with 128 MiB (28 of 28) on the M1, and 14 of 14 on Linux arm64.
- **Robot**, the same 180 suites as for proposal 16 plus the new one, 1 429 tests: the same 2 failures that
  belong to the host (`libgdiplus`, vmnet helper), nothing else.
- `pmp`, `mpu`, `tb_overwrite` and `memory-invalidation` also pass on the final integration build.
