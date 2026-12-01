# Proposal 1 (renode-infrastructure): reduce the per-sync-round overhead of the time framework

Branch: `dwzg/renode-infrastructure` `topic/time-sync-round-overhead` (based on `master` 55ef62e4e).
Commit messages still need the `[#NNNN]` issue number once the issue exists.

## Issue

**Title:** Time framework: every sync round allocates and takes avoidable locks

With a small global quantum (e.g. `emulation SetGlobalQuantum "0.00002"` as needed by the nRF52840 BLE demos) the
master time source runs ~50 000 sync rounds per virtual second. The per-round bookkeeping then dominates; translated
guest code is a small part of the profile. Measured on Renode 1.17.0 (two nRF52840 running the Zephyr BLE HR
central/peripheral samples, `scripts/multi-node/nrf52840-ble-zephyr.resc`, serial execution, 20 µs quantum):

- ~1.45 KB / 28 allocations per sync round (in-process `GC.GetTotalAllocatedBytes` around a `RunFor`, and
  `perf probe` on the CoreCLR allocation helpers with call stacks):
  - `TimeSourceBase.InnerExecute`: a `PhaseExecutor`, its two lists, delegates for every phase and iterators over the
    handles (7 per round);
  - `ExecuteSyncPhase`: `SortedSet.GetViewBetween(...).ToArray()` even when no delayed action is due (3);
  - `HandlesCollection.LatchAllAndCollectGarbage`/`UnlatchAll`: iterators (`Nodes()`, `Concat`) (2–4);
  - `SealableValue.Seal` (BaseCPU seals `PerformanceInMips` every execution round): `DisposableWrapper`, list and
    delegate (3 per CPU round);
  - `HookDescriptorBase.ActivateNewHooks`: LINQ `Where` under a lock before every `ExecuteInstructions` (1 per CPU round).
- `TimeHandle.NotifyStateChanged` calls `MonitorCondition.TryPulseAll` for all 6 conditions on every state change; each
  call does `Monitor.IsEntered` (gate validation) and evaluates the condition, even without waiters. On the critical
  path this was ~10 % (`ObjectNative::IsLockHeld`).
- `IsOnSyncPhaseThread` takes a lock to read an integer; `BaseCPU` computes `ElapsedVirtualHostTimeDifference` (under a
  lock) every round even with `AdvanceImmediately`.

## PR description

**Title:** Time framework: avoid allocations and needless work in every sync round

This series removes per-round allocations and avoidable work from the sync round. There is no functional change:
the order of operations and all results are unchanged.

1. `MonitorCondition`: skip pulsing when there are no waiters.
2. `MonitorCondition`: validate the gate in `TryPulse`/`TryPulseAll` only in debug builds (`Wait`, `Pulse`,
   `PulseAll` still always validate).
3. `TimeSourceBase`: check for due delayed actions before collecting them.
4. `SealableValue`: return an allocation-free scope (struct) from `Seal`; `using(x.Seal())` callers are unaffected.
5. `HookDescriptor`: skip activating new hooks when none was added.
6. `BaseCPU`: don't calculate the virtual-host time difference with `AdvanceImmediately`.
7. `TimeSourceBase`: make `IsOnSyncPhaseThread` lock-free (volatile field).
8. `TimeSourceBase`: iterate time handles without allocating in every sync round (replaces `PhaseExecutor` with
   loops; same order: in serial execution all phases per handle, otherwise each phase for all handles; the readiness
   test still stops at the first handle that is not ready).
9. `HandlesCollection`: latch and unlatch handles without allocating enumerators.

**Results** (Renode 1.17.0 + this series, Apple M1, macOS, .NET 8; capacity = virtual/wall time, mean ± sd, n=6,
interleaved runs, measured at steady state after 12 s virtual warm-up):

| Workload | before | after | |
|---|---|---|---|
| 2 × nRF52840 BLE, serial, 20 µs | 3.80 ± 0.06 | 4.61 ± 0.07 | 1.21× |
| 1 × nRF52840 (central), 20 µs | 7.88 ± 0.15 | 9.73 ± 0.13 | 1.24× |
| 1 × nRF52840 (peripheral), 20 µs | 7.72 ± 0.11 | 9.59 ± 0.10 | 1.24× |
| nRF52840 Zephyr shell demo, 3 s from reset | 13.1 ± 0.3 | 17.3 ± 0.4 | 1.32× |

Allocations: 72.5 → 13.7 MB per virtual second (2 × nRF52840, 20 µs). Gen-0 GCs 93 → 18 per 8 virtual seconds.

**On `master`** (71b928b3; all five proposals applied, no option enabled, so this is the effect of this series plus
the dormant code of proposals 2 and 5; .NET 10, n=6, steady state):

| Workload | `master` | with the series | |
|---|---|---|---|
| 2 × nRF52840 BLE, serial, 20 µs | 0.919 ± 0.008 | 0.952 ± 0.003 | 1.04× |
| 1 × nRF52840 (central), 20 µs | 4.83 ± 0.18 | 7.86 ± 0.49 | 1.63× |
| 1 × nRF52840 (peripheral), 20 µs | 5.33 ± 0.85 | 8.13 ± 0.53 | 1.53× |
| nRF52840 shell demo, 3 s from reset (n=4) | 6.92 ± 1.10 | 12.6 ± 1.8 | 1.82× |
| Zedboard Linux, 3 s from reset (n=4) | 0.443 ± 0.003 | 0.462 ± 0.001 | 1.04× |

Note: `master` is much slower than 1.17.0 for the BLE pair on this host (0.92 vs 3.80) since waiters in
`MonitorCondition` block instead of spinning (8a9ad433d); there the hand-offs dominate even more and this series
alone gains little. Proposal 2 removes the hand-offs.

**Testing:** UnitTests.csproj (all pass); guest-visible results are bit-identical to the unchanged code (UART
output, executed instructions and PC of every CPU and a hash of RAM at a fixed virtual time, with `emulation SetSeed`)
for the BLE pair (5 s and 20 s, 20 µs and 100 µs), an nRF52840 + STM32H753 UART-hub setup, Zedboard Linux,
HiFive Unleashed Linux, the nRF52840 shell and Cortex-M/Cortex-A9 bare-metal workloads.
