# Proposal 2 (renode-infrastructure): opt-in execution of CPUs on the time source thread in serial execution

Branch: `dwzg/renode-infrastructure` `topic/serial-execution-on-time-source-thread`, **stacked on proposal 1**
(`topic/time-sync-round-overhead`, based on `master` 55ef62e4e): it uses `MonitorCondition.HasWaiters` added there.
Review the commits after the last one of proposal 1. Commit messages still need the `[#NNNN]` issue number.

## Issue

**Title:** Serial execution with small quanta is dominated by thread hand-offs

In serial execution (`emulation SetGlobalSerialExecution true`) the master time source grants a quantum to one CPU,
waits until it reports back, then grants to the next. Every grant wakes the CPU's thread and every report wakes the
master, i.e. two hand-offs per CPU and quantum, while only one thread does useful work at any time. With a small
quantum (10 µs in the nRF52840 BLE demos; 20 µs here: 50 000 rounds per virtual second) the hand-offs dominate: ~12 µs per round on
a Raspberry Pi 5, ~10 µs on an Apple M1 VM, of which translated guest code is ~1 %. Host tuning (governor, pinning,
SCHED_FIFO) and spinning before blocking help little, as the cost is inherent to moving the work between threads
(wake-up latency and cache-line transfers of the shared handle state).

## PR description

**Title:** Time: allow executing CPUs on the time source thread in serial execution

Adds `TimeSourceBase.ExecuteSinksOnTimeSourceThread`, exposed in the monitor as
`emulation SetGlobalSerialExecutionOnTimeSourceThread true` (opt-in; effective only with serial execution).

How it works:

- `TimeHandle.TryGrantTimeIntervalAndExecuteInline` replaces `GrantTimeInterval` for sinks implementing the new
  `IInlineTimeSink`. Under the handle's lock it performs exactly the state changes of `GrantTimeInterval` followed by a
  successful `RequestTimeInterval`, then calls `ExecuteInline` on the current thread. The sink reports back as usual and
  the time source calls `WaitUntilDone` as usual (it returns immediately). The order of execution, the handle protocol
  and the virtual time are unchanged.
- It is used only when the sink's own thread waits for a grant in `RequestTimeInterval` (checked under the lock via
  the condition's waiters) and nothing that would change the outcome of that call is pending. Otherwise the regular
  grant wakes the thread, so the fallback is always the existing path.
- The sink's thread keeps waiting during the inline execution. If the sink does not finish the interval (reports a
  break) or can no longer execute inline (pausing, halting, single-stepping, a connected debugger), the waiting call
  returns false and the sink's thread continues along the existing protocol (requests the rest of the interval, is
  unblocked as usual, exits on pause). A pause requested from another thread still returns only after the CPU stopped.
- Supported by `TranslationCPU`; KVM, external, co-simulated and SystemC CPUs keep using their threads.
- Thread identity: `BaseCPU.OnPossessedThread` is true on the executing thread and is used by the pause logic; the
  thread's virtual time stamp is overridden (`TimeDomainsManager.OverrideCurrentThread`, allocation-free); the
  thread's pseudorandom number stream is the CPU thread's one (`PseudorandomNumberGenerator.OverrideCurrentThreadStream`,
  the generators are seeded with the thread name); `SystemBus` validates its per-thread "current CPU" cache, as a
  thread can now execute several CPUs and other code.

Commits:
1. `SystemBus`: validate the cached CPU of the current thread.
2. `TimeDomainsManager`: allow overriding the current thread's time stamp provider.
3. `PseudorandomNumberGenerator`: allow using another thread's generator.
4. `BaseCPU`: extract execution of a granted interval from `CpuThreadBodyInner` (no functional change).
5. `Time`: allow executing CPUs on the time source thread in serial execution.
6. `UnitTests`: tests of executing time sinks on the time source thread.
7. `Time`: execute a single sink on the time source thread also in parallel execution (one machine with one CPU:
   serial and parallel execution are the same thing).

**Results** (Renode 1.17.0 + both proposals, Apple M1, macOS, .NET 8; capacity, mean ± sd, n=6, steady state):

| Workload | before | after | |
|---|---|---|---|
| 2 × nRF52840 BLE, serial, 20 µs | 3.80 ± 0.06 | 8.22 ± 0.16 | 2.17× |
| 1 × nRF52840, serial, 20 µs | 7.88 ± 0.15 | 15.9 ± 2.5 | 2.02× |
| nRF52840 + STM32H753, UART hub, serial, 20 µs | 0.226 ± 0.001 | 0.312 ± 0.002 | 1.38× |
| STM32F4 MPU-heavy RTOS-like workload, serial | 2.40 ± 0.00 | 3.44 ± 0.01 | 1.44× |
| Cortex-A9 CPU-bound workload, serial | 2.10 ± 0.16 | 2.87 ± 0.01 | 1.37× |

**On `master`** (71b928b3 + proposals 1 and 2; .NET 10, n=6, steady state: ≥ 12 s virtual and ≥ 8 s wall warm-up):

| Workload | `master` | with the option | |
|---|---|---|---|
| 2 × nRF52840 BLE, serial, 10 µs (as in the demo; link established) | 0.466 ± 0.003 | 4.91 ± 0.04 | 10.5× |
| 2 × nRF52840 BLE, serial, 20 µs | 0.915 ± 0.004 | 9.12 ± 0.27 | 10.0× |
| 2 × nRF52840 BLE, serial, 100 µs | 4.36 ± 0.10 | 30.0 ± 0.4 | 6.9× |
| 1 × nRF52840 (central), 20 µs | 3.35 ± 0.98 | 18.4 ± 0.1 | 5.5× |
| nRF52840 + STM32H753, UART hub, serial, 20 µs | 0.266 ± 0.002 | 0.371 ± 0.005 | 1.40× |
| nRF52840 shell demo, default (parallel) mode, 3 s from reset (n=4) | 6.55 ± 0.88 | 21.4 ± 0.2 | 3.3× |
| Zedboard Linux, default mode, 3 s from reset (n=4) | 0.451 ± 0.006 | 0.499 ± 0.006 | 1.11× |
| HiFive Unleashed Linux, 3 s from reset (n=4) | 0.281 ± 0.018 | 0.306 ± 0.011 | 1.09× (within noise) |

The factor is larger than on 1.17.0 because `master` blocks waiting threads instead of spinning (8a9ad433d), which
makes every hand-off a kernel wake-up.

In an arm64 Linux VM (where thread wake-ups are expensive) the BLE pair went from 2.66 ± 0.22 to 5.22 ± 0.16 (n=6,
measured in an early, JIT-warm-up-dominated window, so both values are lower than at steady state).

**Testing:** UnitTests.csproj including 4 new tests (inline execution in serial mode, no inline execution in parallel
mode, fallback when a sink cannot execute inline, the remainder of an interval broken inline is executed by the
sink's thread); bit-identical guest-visible results with the option on and off (see proposal 1 for the method) for
2 × nRF52840 BLE, nRF52840 + STM32H753, Zedboard Linux, HiFive Unleashed Linux, Cortex-A53 SMP Linux (4 CPUs, serial)
and the bare-metal workloads; the Robot tests in `tests/unit-tests` and several platform suites with serial and
inline execution forced on by default (see PERFORMANCE.md).

A Robot test is on `dwzg/renode` `topic/time-source-thread-tests` (`tests/unit-tests/time-source-thread-execution.robot`,
shared with proposal 5): the BLE pair connects and exchanges notifications with the option on, the executed
instructions and PCs after 3 s equal those of execution on CPU threads, and a single machine runs on the time source
thread in parallel execution. (At 20 µs the peripheral of this demo never connects, with or without the changes; the
20 µs rows measure a scanning/advertising pair.)

## Addendum (2026-12-01): as the default

Branch: `dwzg/renode-infrastructure` `topic/time-source-thread-default`, one commit on top of this proposal
("Time: Execute CPUs on the time source thread by default"). It only changes the initial value of
`ExecuteSinksOnTimeSourceThread` to true; `emulation SetGlobalSerialExecutionOnTimeSourceThread false` restores
the previous behaviour. Offer it as a second PR after this one, or leave it out: the proposal works without it.

Why it is reasonable as a default: the option only acts where a single CPU executes at a time anyway (serial
execution, or a time source with one CPU), the results are bit-identical, and every case in which the CPU cannot
be executed inline falls back to its own thread.

Measured on `master` with proposals 1–14 applied, no option set in either column (Apple M1, n=6):

| Workload | default off | default on | |
|---|---|---|---|
| Cortex-M4 MPU workload (one CPU) | 3.777 ± 0.015 | 6.206 ± 0.033 | 1.64× |
| Cortex-A9 compute loop (one CPU; medians) | 3.388 | 5.400 | 1.59× |
| Zedboard Linux, first 3 s / seconds 4 to 8 | 1.071 ± 0.011 / 3.598 ± 0.056 | 1.244 ± 0.043 / 4.563 ± 0.138 | 1.16× / 1.27× |
| nRF52840 Zephyr shell | 13.0 ± 3.0 | 20.98 ± 0.08 | 1.6× |
| nRF52840 + STM32H753 hub, serial, 20 µs | 0.392 ± 0.004 | 0.729 ± 0.008 | 1.86× |
| 2 × nRF52840 BLE, serial, 20 µs | 0.951 ± 0.001 | 9.360 ± 0.062 | 9.8× |
| HiFive Unleashed Linux (5 harts, parallel) | 0.712 ± 0.031 | 0.713 ± 0.049 | not affected |

Tested with the default on: 14 configurations bit-identical to the default off; NUnit 629 of 635 pass (6 skipped);
Robot 1196 tests, 1194 pass, 1 skipped, 1 failed (`Zedboard.Should Ping Over Vmnet Helper`, needs a host helper);
RISC-V and multi-core suites as flaky under host load as without it (see `PERFORMANCE.md`, log of 2026-12-01).
