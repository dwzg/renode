# Renode performance work

Goal: make Renode's emulation faster in general, in changes the maintainers can accept upstream.
Baseline: tag `v1.17.0` (renode `ab721d88`, renode-infrastructure `066a7f13c`, tlib `167decf9`).

## Summary

_(filled in at the end)_

## Hosts

| Host | CPU | OS | Runtime | Use |
|---|---|---|---|---|
| H1 `mac` | Apple M1 (4 P + 4 E cores), 16 GB, fanless MacBook Air | macOS 27.0 arm64, native | .NET SDK 8.0.428 (`~/.dotnet`) | primary timing |
| H2 `vm` | same M1, OrbStack VM, 7 vCPUs, 8 GB | Ubuntu 24.04 arm64, kernel 7.0 (OrbStack) | .NET 8.0.34 (Ubuntu package) | `perf` profiling, secondary timing |
| x86-64 | – | – | – | **not available**: no native x86-64 host; Rosetta/emulated numbers would be meaningless for a JIT emulator |

H2 has no hardware PMU counters (`perf` works with `cpu-clock` sampling only).

## Method

- Benchmark client: [`tools/perf/renode_bench.py`](tools/perf/renode_bench.py). Starts a fresh Renode per run
  (`--disable-gui --plain -P <port>`), drives the monitor over the socket, loads the workload, sets
  `emulation SetAdvanceImmediately true`, runs a warm-up with `emulation RunFor`, then measures one more
  `emulation RunFor` of a fixed virtual interval. **Capacity = virtual seconds / wall seconds** of that command.
  Every run executes exactly the same virtual work (same segment of the guest's execution).
  A `--mode sample` variant reads `machine ElapsedVirtualTime` over a wall-clock window instead.
- Builds are interleaved A B B A A B … so slow host drift spreads evenly. Results: mean ± sample standard deviation,
  n ≥ 3 (usually 6). A change counts only when the difference of means exceeds the larger standard deviation.
- Workloads in [`tools/perf/workloads`](tools/perf/workloads); binaries are the public ones used by Renode's own demos.

## Workloads

| Id | Script | What |
|---|---|---|
| W1a | `w1_ble_pair.resc` | 2 × nRF52840, Zephyr BLE HR central + peripheral over the BLE medium (`scripts/multi-node/nrf52840-ble-zephyr.resc` without analyzers) |
| W1b | `w1_nrf_stm32_hub.resc` | nRF52840 (Zephyr BLE HR peripheral) + STM32H753 (Zephyr `uart_passthrough`), UART hub between nRF `uart0` and STM32 `usart2` |
| W1s | `w1_single_central.resc`, `w1_single_peripheral.resc` | one machine of W1a alone |
| W2 | `w2_mpu_ctxswitch_mode{0,1}.resc` | STM32F4 Discovery (Cortex-M4, PMSAv7), synthetic RTOS-like task switching ([source](tools/perf/workloads/src/mpu_ctxswitch/main.c)): 2 tasks with 4 private 1 KiB MPU regions each, ~4 000 switches per virtual second; mode 0 Zephyr-style (MPU disable, RNR/RBAR/RASR, enable), mode 1 FreeRTOS-MPU-style (RBAR with VALID + RASR, MPU stays enabled) |
| W2z | `w2_mpu_userspace.resc`, `w2_mpu_mem_protect.resc` | Zephyr `userspace`/`mem_protect` ztests from `tests/unit-tests/mpu.robot`; too short (< 0.25 s virtual) to measure, used as correctness checks |
| W3 | `w3_cortex_a53_linux.resc` | `scripts/single-node/cortex-a53-linux.resc` (coreboot + ATF + Linux, 4 × Cortex-A53) without analyzer |

W1 settings: `emulation SetGlobalSerialExecution true`, `emulation SetGlobalQuantum "0.00002"` (20 µs) or `"0.0001"`
(100 µs), warm-up 0.5 s, measured 8 s virtual.

## Serial execution on the time source thread

In serial execution (`SetGlobalSerialExecution true`) the master time source grants a quantum to one CPU, waits
until it reports back, then grants to the next one. Every grant wakes the CPU's thread and every report wakes the
master: 4 thread hand-offs per round for two machines. With the new option the master executes the CPU itself:

- `TimeHandle.TryGrantTimeIntervalAndExecuteInline` performs, under the handle's lock, exactly the state changes of
  `GrantTimeInterval` followed by a successful `RequestTimeInterval`, then calls `IInlineTimeSink.ExecuteInline` on
  the current thread. The sink reports back through the usual `ReportBackAndContinue`/`ReportBackAndBreak`, and the
  master calls `WaitUntilDone` as before, which returns immediately. Same order, same handle states, same virtual
  time.
- It is used only when the CPU's own thread is **parked waiting for a grant** in `RequestTimeInterval` (checked
  under the lock via the condition's waiter queue) and nothing that would change the outcome of that call is
  pending (interrupt, delayed grant, blocking state, disabled handle). Otherwise the normal grant wakes the thread.
- The parked thread keeps waiting during the inline execution (its wait condition includes "inline in progress").
  If the CPU does not finish the interval (break) or can no longer execute inline (pause, halt, single-step,
  debugger), the parked thread is released and continues along the existing protocol, e.g. requests the rest of
  the interval and is unblocked as usual. Pausing from another thread therefore still returns only after the CPU
  stopped: `Pause` interrupts the handle and joins the CPU thread, which is released only after the inline run.
- Thread identity: `BaseCPU.OnPossessedThread` is true on the executing thread; `DoPause` uses it (a pause
  requested from code executed inline does not join the parked thread, which would deadlock); the thread's
  virtual time stamp is overridden (`TimeDomainsManager.OverrideCurrentThread`, allocation-free); the bus's cached
  "current CPU" of a thread is validated (`SystemBus`), as a thread can now execute several CPUs and also other code.
- Supported by `TranslationCPU` only; KVM, external, co-simulated and SystemC CPUs keep using their threads.

## Log

Times are local (CET).

- **2026-11-30 17:00** Set up H2 (OrbStack Ubuntu 24.04 VM `renode`), .NET 8 SDK, `perf` 6.8.
- **17:30** v1.17.0 builds from source on H2 (`./build.sh`; `--skip-fetch` fails because `lib/resources` is
  downloaded by the build, not a submodule; `--net` is a no-op in 1.17).
- **17:35** First W1a numbers on H2 (20 µs, serial): capacity ≈ 2, i.e. ~10 µs wall per sync round
  (50 000 rounds per virtual second), in line with the reported 12 µs on a Raspberry Pi 5.
- **17:40** Release vs source build on H2: official `renode-1.17.0.linux-arm64-portable` (bundled .NET 8.0.16)
  1.57 ± 0.07 vs source build (system .NET 8.0.34) 2.53 ± 0.55 (n=4, 2 s measured).
  The source build's results are bimodal (≈1.7 or ≈3.0, 8 runs: 2.24 ± 0.62).
- **17:50** Noise investigation on H2: pinning Renode to one vCPU (`taskset -c 3`) 1.74 ± 0.11; two vCPUs
  1.49 ± 0.20; four vCPUs 2.72 ± 0.44. A sync round is a chain of thread wake-ups; in a VM each wake-up of a
  thread on an idle vCPU is an IPI to a halted vCPU, scheduled by macOS on a P or an E core. H2 is therefore
  unsuitable for timing this workload; it stays for profiling.
- **18:05** Built v1.17.0 natively on H1 (macOS arm64). W1a 2 s measured: 1.90 ± 0.16 (n=8);
  8 s measured: **2.81 ± 0.08** (n=6). The first seconds of W1a (scanning, connection set-up) are heavier, so
  capacity depends on the measured segment; with a fixed segment the 8 s window is stable to ±3 %.
  Decision: H1 is the primary timing host; W1 measures 8 s after 0.5 s warm-up.
- **18:10** Release vs source on H1 (8 s): release (bundled .NET 8.0.16) 2.92 ± 0.09, source 2.79 ± 0.09 (n=5):
  within noise (−4.5 %, ~1.5 sd). The source build reproduces the release.
- **18:15** W1 baseline on H1 (n=6): pair 20 µs 2.84 ± 0.07, pair 100 µs 6.27 ± 0.31, central alone 20 µs
  4.30 ± 0.32, peripheral alone 20 µs 4.17 ± 0.39, nRF+STM32 hub 20 µs 0.220 ± 0.003 (the STM32H753 sample is
  compute-bound, not sync-bound).
- **18:20** Profiling set-up on H2: Microsoft .NET 8.0.34 runtime (`dotnet-install.sh`), `libcoreclr` symbols via
  `dotnet-symbol`, `DOTNET_PerfMapEnabled=1` **and `DOTNET_EnableWriteXorExecute=0`** (otherwise JIT code is in
  `memfd:doublemapper` and perf maps do not apply), warm-up 6 s (tiered PGO instrumentation still active before).
  [`tools/perf/perf_critical.py`](tools/perf/perf_critical.py) drops samples whose stack shows waiting
  (SpinWait, sched_yield, futex, SemaphoreSlim/Monitor waits, …) and ranks the rest.
- **18:30** Per-round counts (W1a, 20 µs, 50 000 rounds per virtual second):
  - `strace -c -f`: only 3 606 futex calls but 1.53 M `sched_yield` in 200 000 rounds: waiting threads spin
    (SemaphoreSlim spin + `Thread.Yield`) and rarely block. The hand-off cost is spin-detection latency and
    cache-line transfers, not kernel wake-ups; this is why replacing the wait primitive gained little.
  - Allocations: 72.6 MB per virtual second = **~1.45 KB and 28 allocations per round**
    (in-process `GC.GetTotalAllocatedBytes` around the measured `RunFor`, and `perf probe` uprobes on the
    CoreCLR allocation helpers with call graphs). 13.8 on the master thread (`InnerExecute` 7: PhaseExecutor, lists,
    delegates, iterators; `ExecuteSyncPhase` 3: `GetViewBetween` view, `ToArray`, `Clear`; `UnlatchAll`/`Concat` 2),
    14 on the CPU threads (`SealableValue.Seal` 3 per CPU round, `ActivateNewHooks` 1, MMIO ~0.7).
  - Lock contentions: 57 in 2.9 s (negligible); gen-0 GCs: 32 per wall second.
- **18:40** Critical path (active samples of master + 2 CPU threads, W1a 20 µs, H2): active samples are ~79 % of
  wall, the remaining ~21 % is hand-off latency. Of the active time: `TlibExecute` (guest code + MMIO) 15.9 %,
  `NotifyStateChanged` 19 % (half of it `Monitor.IsEntered` in `MonitorCondition.ValidateGate` for 6 conditions per
  state change), Monitor enter/exit ~28 %, `ReportTimeProgress` 11 %, `SealableValue.Seal/Dispose` 10.7 %,
  `UnlatchAll` 7.4 %, `ExecuteSyncPhase` 6 %. Logging is minor (~550 warnings per virtual second).
- **19:00** Micro-optimisations of the sync round (infrastructure `perf/integration`, 7 commits). Change 1 alone
  (MonitorCondition fast path) on H1: 2.92 ± 0.07 vs 2.95 ± 0.17 — within noise. All 7: **3.18 ± 0.06 vs
  2.83 ± 0.12 (+12.4 %)** on H1; on H2 3.26 ± 0.23 vs 2.66 ± 0.22 (+23 %). Allocations drop from 72.5 to 13.7 MB per virtual
  second (1.45 KB → 0.27 KB per round; gen-0 GCs 93 → 18 in the measured 8 s).
- **19:20** Re-profile after micro-optimisations: Monitor enter/exit ~23 % of active time (the per-handle lock is
  taken alternately by the master and the CPU thread, so its cache line moves between cores on every acquire);
  hand-off latency ~28 % of wall. What remains is structural.
- **19:40** Structural change: **execute CPUs on the time source thread in serial execution** (opt-in,
  `emulation SetGlobalSerialExecutionOnTimeSourceThread true`). Design: see "Serial execution on the time source
  thread" above. W1a 20 µs: H1 **4.28 ± 0.30 vs 2.90 ± 0.08 (1.47×)**; H2 **5.22 ± 0.16 vs 2.66 ± 0.22 (1.97×)**
  (n=6, interleaved). In the H2 profile the CPU threads are idle and 98.8 % of the work runs on the master thread.
- **20:00** Correctness of the micro-optimisations and the inline execution:
  - Infrastructure NUnit tests (`UnitTests.csproj`): 609 passed, 6 skipped, 0 failed.
  - Determinism tool [`tools/perf/determinism.py`](tools/perf/determinism.py): runs a workload for a fixed virtual
    time and records UART output, executed instructions and PC of every CPU, and a SHA-256 of a RAM range of every
    machine. **Pristine v1.17.0 is not reproducible run to run unless the seed is fixed** (`emulation SetSeed`),
    so all checks fix it.
  - First result: micro-optimisations (c1, c7) and the inline build with the option off are bit-identical to
    v1.17.0; **inline on was not** (12 966 329 vs 12 964 784 instructions after 5 s). Cause:
    `PseudorandomNumberGenerator` keeps one generator per thread, seeded with the thread's *name*; executed on the
    master thread, both CPUs drew from the master's stream. Fix: `OverrideCurrentThreadStream`, used during inline
    execution (the CPU uses its own thread's stream). After the fix: **bit-identical** for W1a 5 s and 20 s at 20 µs
    and 100 µs, and W1b 3 s (nRF52840 + STM32H753, UART hub, both UARTs).
  - Bench client bug found on the way: the monitor can print an extra prompt after a long `RunFor`, which shifted
    command outputs by one; the client now ends every command with an `echo` sentinel.
- **20:20** Full W1 suite on H1 (n=6), see table "Results". Inline: 1.53× (20 µs pair), 1.46× (100 µs pair),
  1.35–1.38× (single machines), 1.36× (W1b, compute-bound; the waiting threads no longer spin on other cores).
- **20:30** W2: the Zephyr MPU ztests finish within 0.25 s virtual (0.5–0.9 s wall, mostly start-up), so they can't
  show MPU overhead. Wrote a small public synthetic workload instead (see Workloads).
- **20:40** tlib PMSAv7/PMSAv8 (`perf/mpu-tlb-flush`): no flush on RNR writes; flush on region writes only when the
  value changes (PMSAv7: and the MPU is enabled). W2 mode 0 2.43 ± 0.03 vs 2.14 ± 0.03 (+13.5 %), mode 1
  2.65 ± 0.03 vs 2.30 ± 0.01 (+15.0 %). Profile (H2, CPU thread): memset + tlb_flush 4.7 % → 1.25 % (mode 0),
  5.1 % → 2.8 % (mode 1); the gain is larger because every full flush also forces TLB and jump-cache refills.
- **21:00** Second tlib commit: flush only the pages affected by a changed region (old and new range, plus the
  page of the unaligned base; full flush above 64 pages), and no flush when *disabling* the MPU (every access is
  allowed then, so cached entries stay valid). W2 cumulative: mode 0 **+15.6 %** (2.52 ± 0.03 vs 2.18 ± 0.08),
  mode 1 **+17.2 %** (2.74 ± 0.03 vs 2.34 ± 0.03); bit-identical (UART, RAM hash, instruction count, 3 s).
  `tests/unit-tests/mpu.robot` + `tests/platforms/ARMv8M.robot`: 9/9 OK.
