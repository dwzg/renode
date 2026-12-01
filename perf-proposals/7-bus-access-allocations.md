# Proposal 7 (renode-infrastructure): cheaper peripheral accesses (no allocations, fewer lookups)

Branch: `dwzg/renode-infrastructure` `topic/bus-access-allocations` (5 commits, based on `master` 55ef62e4e,
independent of the other topics). Commit messages need the issue number.

## Issue

**Title:** Every peripheral access allocates and takes several locks before it reaches the peripheral

A guest that polls a peripheral register (here: Zephyr on an STM32H753 polling its USART) spends most of the time
on the way to the register, not in the model. Per access of a CPU on `master`:

- `SystemBus.TryGetTag` creates a closure and a delegate for its binary search (also when there are no tags);
- `IsAddressRangeLocked` looks up the context's collection under a lock and searches it and the global one with
  `Enumerable.Any` — a closure, a delegate and a boxed `HashSet` enumerator each — although usually no range was
  ever locked;
- `ThreadLocalContext.Initialize` reads the thread-local stack twice;
- `CpuThreadPauseGuard.Initialize` allocates an `object` as a marker;
- `PeripheralRegister.ReadInner`/`WriteInner` allocate a `List`, a `Distinct` iterator with its set, and (writes)
  a `Where` iterator over the tags, also when no field changes;
- `ContextKeyDictionary.TryGetValue` does three dictionary lookups where two suffice.

Measured with `GC.GetTotalAllocatedBytes`: **1.70 GB allocated per virtual second** (55 gen-0 collections in 2 s) for
the nRF52840 + STM32H753 setup below.

## PR description

**Title:** Bus: don't allocate on peripheral accesses, skip the locked-range lookup when nothing is locked

1. `Registers`: create the list of changed fields when the first field changes; iterate the tags without LINQ.
   (A write visits each field once, so its list needs no `Distinct`.)
2. `SystemBus`: binary search of the tags without a delegate; read the thread-local context stack once.
3. `TranslationCPU`: share the pause guard's "initialized" marker instead of allocating it per access.
4. `Range`: `MinimalRangesCollection.Contains*` as loops instead of `Enumerable.Any`.
5. `SystemBus`: remember if any address range has ever been locked and skip the lookup otherwise; one dictionary
   lookup less in `ContextKeyDictionary.TryGetValue`.

No functional change intended.

**Results** (Apple M1, macOS, upstream `master` with the other proposals applied; capacity = virtual/wall,
mean ± sd, n=6):

| Workload | before | after | |
|---|---|---|---|
| nRF52840 + STM32H753 (Zephyr `uart_passthrough`, polls the USART), UART hub, serial, 20 µs, CPUs on the time source thread | 0.439 ± 0.006 | 0.572 ± 0.010 | **1.30×** |
| Cortex-M4, MPU reprogrammed on each context switch, two variants | 2.57 ± 0.01 / 2.78 ± 0.01 | 2.61 ± 0.01 / 2.81 ± 0.01 | +1.2–1.6 % |
| Zedboard Linux, first 3 s | 0.563 ± 0.008 | 0.572 ± 0.009 | within noise |
| HiFive Unleashed Linux, Cortex-A53 SMP Linux, Cortex-A9 compute loops, nRF52840 shell | | | within noise |

Step by step on the first workload (each n=6, measured against the previous step):

| Step | capacity | allocated per virtual second |
|---|---|---|
| before | 0.437 ± 0.005 | 1698 MB |
| 1 + 2 registers, tag search, thread-local | 0.488 ± 0.003 (+11.6 %) | 864 MB |
| 3 pause guard marker | 0.480 ± 0.005 → 0.493 ± 0.002 (+2.7 %) | 747 MB |
| 4 range collection | 0.494 ± 0.005 → 0.516 ± 0.005 (+4.4 %) | 122 MB |
| 5 locked-range fast path, dictionary lookup | 0.515 ± 0.007 → 0.582 ± 0.005 (+13.2 %) | 122 MB |

Against unmodified `master` the same workload goes from 0.264 ± 0.001 to 0.572 ± 0.010 (2.17×) with all proposals
and CPUs on the time source thread, and from 0.266 ± 0.001 to 0.356 ± 0.004 (1.34×) with no option enabled.

In an arm64 Linux VM on the same machine the first workload goes from 0.334 ± 0.014 to 0.533 ± 0.009 (+60 %,
together with proposal 6; n=6): locks and thread-static accesses are more expensive there.

**Testing:** UnitTests.csproj (635 tests: 629 passed, 6 skipped); Robot: all suites of `tests/unit-tests` plus NRF52840,
STM32F4_Discovery, Zedboard, ARMv8M, ARMv8M-TrustZone, ARMv8A-Linux, ARMv8R, ARMv8R-PMSA, HiFive_Unleashed, STM32H7
and nucleo_h753zi platform suites (1182 tests, default execution mode: all pass except `Zedboard.Should Ping Over Vmnet Helper`, which needs a host helper and fails without the change as well); `sysbus.robot` covers locked ranges (globally, per CPU, partial
unlock, wide accesses over range boundaries); a locked range is still locked after `Save`/`Load` (checked by hand).
Guest-visible results bit-identical to pristine `master` for the 14 configurations listed in proposal 6
(UART output, executed instructions and PC of every CPU, SHA-256 of RAM; fixed seed).
