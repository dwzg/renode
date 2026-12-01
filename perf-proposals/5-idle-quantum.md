# Proposal 5 (renode-infrastructure + tlib): idle quantum — grant longer intervals when all CPUs are idle

Branches: `dwzg/renode-infrastructure` `topic/idle-quantum`, **stacked on proposals 1 and 2** (review the last 5
commits); `dwzg/tlib` `topic/is-idle-export` (1 commit, based on `master` c9eea673, independent of the other tlib
topics). The infrastructure part works without the tlib commit (optional import), but then never finds a CPU idle.
Commit messages still need the `[#NNNN]` issue number.

## Issue

**Title:** Idle systems pay the full sync-round cost for every quantum

With a small quantum, an idle system (all CPUs in WFI) still runs one full sync round per quantum. Two nRF52840
running the Zephyr BLE heart-rate samples (`scripts/multi-node/nrf52840-ble-zephyr.resc`, 10 µs quantum, connected
and exchanging notifications) execute guest instructions for less than 1 % of the virtual time (14 M instructions
per machine in 20 s on a 100 MIPS core); the Zephyr
shell demo on one nRF52840 executes 31 137 instructions in 60 virtual seconds. Nearly all rounds are empty for every
machine, but each costs as much as a busy one.

Within one granted interval `BaseCPU` already skips WFI time up to the nearest limit of the machine's clock source.
The time source could use the same knowledge across quanta.

## PR description

**Title:** Time: grant longer time intervals when all sinks are idle (opt-in)

Adds `TimeSourceBase.IdleQuantum` (monitor: `emulation SetGlobalIdleQuantum "<seconds>"`), disabled by default,
supported by the master time source when sinks are executed on its thread
(`emulation SetGlobalSerialExecutionOnTimeSourceThread true`, proposal 2).

At a sync point, when
- every sink is idle: a disabled handle, or a CPU for which `tlib_execute` would return "waiting for interrupt" at
  once (new `tlib_is_idle` export, the check `cpu_exec` starts with) and nothing is queued for it (actions for the
  CPU thread, translation cache clearing, instructions to skip, profiler, debug mode), and
- no event is due for K ≥ 2 quanta: the nearest limit of every machine's clock source (new
  `RegisterNearestEventProvider`, registered by `Machine`) and the earliest delayed action of the time source,

then K quanta are granted at once (at most `IdleQuantum`). Nothing can happen in the emulation during this time; the
quantum containing the event is granted as usual, so the synchronisation between machines is unchanged.
`BaseClockSource.Advance` is lazy below the nearest limit, so one advance of K·Q is the same as K advances of Q.

Not used while `SyncHook` or `SinksReportedHook` have subscribers (event player, peripheral access profiler, pending
reset or pause), while a `set … and revert after` command for externals is queued, or when any sink is not executed
on the time source thread.

What changes (documented on the property): events from **outside** the emulation (host UART or network input,
monitor commands) that arrive during an idle interval are handled at its end, i.e. with `IdleQuantum` accuracy
instead of `Quantum`; with real-time pacing (no `AdvanceImmediately`) this is also the added input latency, so
`IdleQuantum` should stay in the millisecond range there. There are fewer sync points (`NumberOfSyncPoints`).

Commits (infrastructure):
1. `Time`: let time sinks executed on the time source thread report being idle.
2. `TranslationCPU`: tell if the CPU waits for an interrupt (`tlib_is_idle`, optional import).
3. `TimeSourceBase`: add providers of the time to the nearest event (`Machine`, `SetAndRevertAfterCommand`).
4. `Time`: grant longer time intervals when all sinks are idle.
5. `UnitTests`: tests of the idle quantum.

**Results** (`master` 71b928b3 + proposals 1, 2, 5; Apple M1, macOS, .NET 10; capacity = virtual/wall time,
mean ± sd, n=6, interleaved, steady state: ≥ 12 s virtual and ≥ 8 s wall warm-up):

| Workload | `master` | inline (proposal 2) | + idle 1 ms | + idle 10 ms |
|---|---|---|---|---|
| 2 × nRF52840 BLE, serial, 10 µs (as in the demo; link established) | 0.466 ± 0.003 | 4.91 ± 0.04 | 43.9 ± 0.9 (94×) | 49.6 ± 0.6 (107×) |
| 2 × nRF52840 BLE, serial, 20 µs | 0.915 ± 0.004 | 9.12 ± 0.27 | 50.7 ± 0.9 (55×) | 58.4 ± 1.4 (64×) |
| 2 × nRF52840 BLE, serial, 100 µs | 4.36 ± 0.10 | 30.0 ± 0.4 | 56.4 ± 1.2 (13×) | 63.2 ± 4.1 |
| 1 × nRF52840 BLE central, 20 µs | 3.35 ± 0.98 | 18.4 ± 0.1 | 142 ± 1 (42×) | 160 ± 19 |
| 1 × nRF52840 BLE peripheral, 20 µs | 5.20 ± 1.37 | 17.6 ± 0.1 | 99.5 ± 0.9 (19×) | 112 ± 2 |
| nRF52840 shell demo, default settings, 3 s from reset (n=4) | 6.55 ± 0.88 | 21.4 ± 0.2 | 42.8 ± 0.4 (6.5×) | 48.9 ± 0.1 |
| nRF52840 + STM32H753 (busy), UART hub, 20 µs | 0.266 ± 0.002 | 0.371 ± 0.005 | 0.371 ± 0.002 | 0.365 ± 0.005 |

Busy systems are unaffected (the check costs one `tlib_is_idle` call per CPU and round, only with the option on).

**Testing:** UnitTests.csproj (3 new tests: idle grant, a non-idle sink prevents it, events and delayed actions are
not crossed); guest-visible results bit-identical to pristine `master` (UART output, executed instructions and PC of
every CPU, SHA-256 of RAM at a fixed virtual time, fixed seed) with inline execution and `IdleQuantum` 1 ms for
14 configurations (BLE pair at 20 µs and 100 µs, single nRF52840s, nRF52840 + STM32H753, Cortex-M MPU and Cortex-A9
PMU workloads, Cortex-A53 SMP Linux, Zedboard Linux, HiFive Unleashed Linux, nRF52840 shell), and with 10 ms for
60 s of the BLE pair and of the shell demo. The BLE pair at 10 µs (live link) is identical over 20 s with 1 ms and 10 ms.
A Robot test is on `dwzg/renode` `topic/time-source-thread-tests` (see proposal 2).
