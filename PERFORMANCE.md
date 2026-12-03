# Renode performance work

Goal: make Renode's emulation faster in general, in changes the maintainers can accept upstream.
Baseline: tag `v1.17.0` (renode `ab721d88`, renode-infrastructure `066a7f13c`, tlib `167decf9`).

## Summary

Fourteen topics, each a branch on upstream `master` in the `dwzg` forks, each with issue and PR text in
[`perf-proposals/`](perf-proposals). Nothing was opened upstream. Numbers: upstream `master`, Apple M1, native macOS,
steady state, mean ± sd, n=6 (full tables in "Results").

**All fourteen together, with topic 2 as the default (your decision of 2026-12-01) and no option set, against
pristine `master` (H1, n=6):** MPU-heavy Cortex-M 2.06 → 6.21 (**3.01×**), Zedboard Linux 0.437 → 1.244 (**2.84×**;
seconds 4–8: 1.72 → 4.56, 2.65×), Cortex-A9 compute 1.94 → 5.40 (**2.78×**), nRF52840 + STM32H753 hub, serial,
20 µs 0.262 → 0.729 (**2.79×**), BLE pair, serial, 20 µs 0.903 → 9.36 (**10.4×**), HiFive Unleashed Linux
0.293 → 0.713 (**2.43×**), Cortex-A53 SMP Linux boot 0.304 → 0.580 (**1.91×**). The topic branches themselves keep
topic 2 opt-in; the default is one more commit on a branch of its own (`topic/time-source-thread-default`).
Without that commit: Cortex-M 1.83×, Zedboard 2.45×, Cortex-A9 1.74×, hub 1.50×, BLE pair 1.05×. A good part of
the gain of the Linux boots comes from topics 8 and 12 and **applies to arm64 hosts only**.

**The same on a real x86-64 host (H3, Ryzen 9 5950X, measured 2026-12-02, n=6): the full stack is faster than
pristine `master` on every workload, by smaller factors.** MPU-heavy Cortex-M 5.22 → 10.97 (**2.10×**), BLE pair,
serial, 20 µs 2.77 → 20.05 (**7.24×**), nRF52840 + STM32H753 hub, serial, 20 µs 0.365 → 0.725 (**1.99×**),
Cortex-A9 compute 3.92 → 6.61 (**1.69×**), HiFive Unleashed Linux 0.601 → 0.866 (**1.44×**), Zedboard Linux
0.850 → 1.087 (**1.28×**; seconds 4–8: 3.37 → 4.55, 1.35×), Cortex-A53 SMP Linux boot 0.572 → 0.633 (**1.11×**).
Pristine `master` is about twice as fast there as on the M1 for the Linux boots, because the i386 backend always
had what topics 8 and 12 add on arm64. All 14 configurations are bit-identical between `master` and the full
stack on that host too. Tables, and each topic alone, in "Results".

| # | Topic (repo, branch) | Default behaviour | Effect |
|---|---|---|---|
| 1 | Sync-round overhead (infrastructure `topic/time-sync-round-overhead`, 9 commits) | unchanged, no option | single nRF52840 at 20 µs 4.8 → 7.9 (1.6×); allocations −81 % (72.5 → 13.7 MB per virtual second on 1.17.0) |
| 2 | Execute CPUs on the time source thread (infrastructure `topic/serial-execution-on-time-source-thread`, stacked on 1, 7 commits; **as the default:** one more commit, `topic/time-source-thread-default`) | **opt-in** `emulation SetGlobalSerialExecutionOnTimeSourceThread true`; default with the extra commit | BLE pair, serial, 20 µs: 0.92 → 9.1 (**10×**; 2.2× on 1.17.0); 10 µs (live link): 0.47 → 4.9 (10.5×); single machines 3.3–5.5× |
| 5 | Idle quantum (infrastructure `topic/idle-quantum`, stacked on 2, 5 commits; tlib `topic/is-idle-export`) | **opt-in** `emulation SetGlobalIdleQuantum "0.001"` | BLE pair 20 µs 0.92 → 50.7 (**55×**), 10 µs (live link) 0.47 → 43.9 (94×); nRF52840 shell demo 6.6 → 42.8 |
| 3 | MPU writes without needless TLB flushes (tlib `topic/arm-mpu-tlb-flush`, 2 commits) | unchanged, no option | MPU-heavy Cortex-M +16–17 % |
| 4 | PMU block-header fix (tlib `topic/arm-pmu-block-header`, 2 commits) | unchanged, no option | 32-bit Cortex-A/R: +14 % with the PMU **off** (the helper was called for every block by mistake), +4–10 % with it on |
| 6 | No address translation when marking TBs dirty (tlib `topic/mark-tbs-dirty-walk`, 1 commit) | unchanged, no option | on arm64 hosts **without topic 8**: Zedboard Linux +20 %, Cortex-A53 Linux boot +14 %, HiFive Unleashed Linux +11 %, STM32H753 polling a UART +17 %, MPU workload +3 %. **With topic 8 (and presumably on x86-64): +4 % for the UART-polling guest, nothing measurable on the Linux boots** |
| 7 | Cheaper peripheral accesses: no allocations, no locked-range lookup when nothing is locked (infrastructure `topic/bus-access-allocations`, 5 commits) | unchanged, no option | register-polling guest (STM32H753 UART) **+30 %**; allocations 1698 → 122 MB per virtual second; MPU workload +1.5 % |
| 8 | aarch64 host backend: shortest immediates, immediate offsets and operands, **inline TLB lookup** (tlib `topic/aarch64-host-codegen`, 7 commits) | unchanged, no option; **arm64 hosts only** | on top of 1–7: **Zedboard Linux +44 %, HiFive Unleashed Linux +44 %, Cortex-A53 boot +31 %**, hub +21 %, MPU workload +18 %, Cortex-A9 compute +21 % |
| 9 | RISC-V: no TLB flush when `SUM` or `MPP` change (tlib `topic/riscv-sum-tlb`, 2 commits; test in renode `topic/riscv-sum-test`) | unchanged, no option; host-independent | **HiFive Unleashed Linux +27 %** (1.25 million flushes in its first 3 s, 96 % from SUM) |
| 10 | `save_globals` without a call per global (tlib `topic/tcg-save-globals`, 1 commit) | unchanged, no option; host-independent | while code is translated: Cortex-A53 boot +12 %, Zedboard Linux +4–5 %; nothing at steady state |
| 11 | Leaner block preparation helper (tlib `topic/block-preparation-helper`, 1 commit) | unchanged, no option; host-independent | on top of 1–10: **Cortex-A9 compute +17–19 %**, MPU workload +8 %, Zedboard Linux +7 %; other boots within noise |
| 12 | aarch64 host backend, part 2: TCG frame on the stack, direct branch in `exit_tb`, direct `BL` to helpers (tlib `topic/aarch64-host-codegen-2`, 3 commits on top of topic 8) | unchanged, no option; **arm64 hosts only** | on top of 1–11: Zedboard Linux +7 %, Cortex-A9 compute +4 %, MPU workload +2 %; other boots within noise |
| 14 | Arm guests: no TLB flush when the domain access control register alternates between two values (tlib `topic/arm-domain-access-tlb`, 1 commit; test in renode `topic/arm-domain-access-test`) | unchanged, no option; host-independent | on top of 1–13: **Zedboard Linux +16 % once user space runs** (seconds 4–8: 3.04 → 3.53; +24 % with the opt-in of topic 2), +8 % in its first 3 s. Linux toggles the register on every kernel entry/exit and user access: 94 000 TLB flushes per virtual second before |
| 13 | Arm guests: flags of ADD/SUB/CMP/CMN computed inline instead of in a helper (tlib `topic/arm-inline-add-sub-flags`, 1 commit; test in renode `topic/arm-arithmetic-flags-test`) | unchanged, no option; host-independent | on top of 1–12: **MPU workload (Thumb) +14 %**, Cortex-A9 compute +5 %; Zedboard Linux boot unchanged |

| 16 | Cheaper reads and writes of peripheral registers (infrastructure `topic/register-access`, 3 commits on top of topic 7) | unchanged, no option; host-independent | on top of 1–15: **register-polling guest (nRF52840 + STM32H753 hub) +21 %** (0.710 → 0.858); nothing measurable for guests with few peripheral accesses |
| 17 | Victim TLB: pages that share a TLB entry no longer get a new translation on every access (tlib `topic/victim-tlb`, 1 commit; test in renode `topic/victim-tlb-test`) | unchanged, no option; host-independent | on top of 1–16: **hub +6 %** (0.838 → 0.889; its polling loop alternates between two pages with the same TLB index, 1.3 million refills per second before); nothing measurable elsewhere |
| 18 | tlib functions are called directly instead of through three delegates and a marshalling stub (infrastructure `topic/native-direct-calls`, 1 commit) | unchanged, no option; host-independent | on top of 1–17: **BLE pair, serial, +3 %** (20 µs: 9.42 → 9.69; 10 µs: 5.00 → 5.16); nothing measurable where the time is not in synchronisation |
| 19 | **aarch64 Linux hosts only, launcher scripts:** `GLIBC_TUNABLES=glibc.rtld.optional_static_tls=4096`, so that the thread-local data of the .NET runtime is reached without a call into the dynamic linker (renode `topic/linux-arm64-static-tls`, 1 commit) | unchanged; no code change | Linux arm64 VM (H2): **hub +10 %** (0.825 → 0.919 and 0.809 → 0.889); other workloads within noise. Measured in a VM only |
| 20 | The block header counts the instructions of a block when it is entered; the total is derived instead of updated per block (tlib `topic/block-instructions-count`, 1 commit on top of topic 11) | unchanged: every reader gets the same values as before, also in the middle of a block; changes what three fields of the CPU state mean | on top of 1–19, M1, n=8: **MPU workload +2.4 %** (6.256 ± 0.038 → 6.405 ± 0.021), **Cortex-A9 compute +4.8 % / +4.9 %** (medians, PMU off / on); boots and hub within noise |

| 15 | **Bug fix, not performance:** 8-byte accesses at addresses ≡ 4 (mod 8) skip the PMP/MPU check on x86-64 hosts (tlib `topic/tlb-one-shot-flag`, 1 commit; tests in renode `topic/partial-page-protection-test`) | fixes guest-visible behaviour on x86-64 hosts | shown on H3 with pristine `master`; fix verified on arm64 and with the i386 backend under Rosetta (33 of 33 tests, 28 of 28 bit-identical); on `topic/integration` since 2026-12-02 |

**Round of 2026-12-02, afternoon (topics 16 and 17, measured on the M1 only; the x86-64 host was offline):** both
came out of a new profile of the stack and both help guests that access peripherals a lot. Together the hub
workload goes from 0.710 to 0.889 (**+25 %** on top of topics 1–15, 3.4× pristine `master`). Other workloads are
unchanged within noise. Both are in `topic/integration`.

**Round of 2026-12-02, evening (topics 18 and 19; the x86-64 host still offline):** two small ones from a profile
of the BLE pair, where guest code is only 6 % of the samples and the rest is synchronisation. Topic 18 is
measured on the M1 (+3 % for the pair). Topic 19 is a setting for glibc and only exists on aarch64 Linux; it is
measured in the Linux VM (+10 % for the hub). Both are in `topic/integration`. The same profiles also show what
is left for guests that only compute: see the first item of "Open hot spots".

**Round of 2026-12-03 (topic 20; both ways to make the block header cheaper tried, as asked):** cheaper counting
(way (b)) is kept: +2.4 % for the MPU workload and +5 % for the Cortex-A9 compute workload, bit-identical, boots
within noise; it is in `topic/integration`. A header generated inline by the aarch64 backend (way (a)) is
rejected: on top of (b) it adds 3–4 % for the Cortex-A9 workload only and makes the Zedboard boot 5 % slower,
because every block gets larger and the translation cache fills sooner (see "Tried and rejected").

Where things are (all based on upstream `master`: renode 71b928b3, infrastructure 55ef62e4e, tlib c9eea673):

- `dwzg/renode-infrastructure`: `topic/time-sync-round-overhead` → `topic/serial-execution-on-time-source-thread` →
  `topic/idle-quantum` (stacked), `topic/bus-access-allocations` → `topic/register-access` (stacked), `topic/native-direct-calls`.
- `dwzg/tlib`: `topic/arm-mpu-tlb-flush`, `topic/arm-pmu-block-header`, `topic/is-idle-export`,
  `topic/mark-tbs-dirty-walk`, `topic/aarch64-host-codegen` → `topic/aarch64-host-codegen-2` (stacked),
  `topic/riscv-sum-tlb`, `topic/tcg-save-globals`,
  `topic/arm-inline-add-sub-flags`, `topic/arm-domain-access-tlb`, `topic/tlb-one-shot-flag`, `topic/victim-tlb`,
  `topic/block-preparation-helper` → `topic/block-instructions-count` (stacked).
- `dwzg/renode`: `topic/time-source-thread-tests` (Robot test for topics 2 and 5), `topic/riscv-sum-test` (Robot
  test for topic 9), `topic/arm-arithmetic-flags-test` (Robot test for topic 13), `topic/arm-domain-access-test` (Robot test for topic
  14), `topic/linux-arm64-static-tls` (topic 19), `topic/perf-benchmarks` (this file, the proposals, tools and raw results on `master`),
  `perf/benchmarks` (the same on v1.17.0, with history).
- Everything combined, not for upstream: `topic/integration` in all three forks;
  `git clone --recursive -b topic/integration https://github.com/dwzg/renode` builds the measured stack.
- The first versions on v1.17.0 are the `perf/*` branches of the infrastructure and tlib forks.

Targets:

- **Multi-machine, serial, 20 µs: ≥ 2× — reached without any option** now that topic 2 is the default (BLE pair
  10.4×, hub 2.79×). As measured before with the opt-in: BLE pair
  10× on `master` (2.2× on 1.17.0) and far more with topic 5; nRF52840 + STM32H753 UART hub **2.70×** (2.17×
  before topic 8). Without any option: BLE pair 1.04× (`master`) to 1.21× (1.17.0), hub 1.48× — not reached.
- **MPU-heavy Cortex-M: done** (no flush on region-number writes or unchanged values; only affected pages flushed);
  1.83× in total with the cheaper block header and flag arithmetic of topics 11–13.
- **Cortex-A boot: 1.79× (Cortex-A53 SMP) and 2.42× (Zedboard) on arm64 hosts**, from topics 6, 8, 10, 11, 12 and
  14 (the last one is host-independent and grows with the share of user space: +16 % after the kernel has started).
  PMU counting is cheaper and no longer runs when the PMU is off. **Block preparation is cheaper** (topic 11: a
  leaner helper; generating it inline was faster at steady state but made boots slower, and was rejected).
- **Anything else the profiles reveal:** the aarch64 host backend (topics 8 and 12), RISC-V TLB flushes (topic 9,
  HiFive Unleashed Linux **2.51×** in total) and their Arm counterpart, flushes on every write to the domain access
  control register (topic 14), `save_globals` (topic 10), peripheral accesses (topic 7), the Arm flag helpers
  (topic 13).
- **Semantics:** all kept changes are bit-identical to the unchanged code on every workload (UART output, executed
  instructions and PC per CPU, RAM hash; fixed seed), including both options.

Not reached / not measured:

- **x86-64: measured on real hardware since 2026-12-02** (H3; see "Results"). What carries over and what
  does not:
  - **Topics 8 and 12 do nothing on x86-64 hosts**; the i386 backend already has all of it.
  - **Topic 6 gains nothing measurable there**, as expected: on x86-64 hosts only slow-path stores (peripherals,
    pages with code, TLB misses) call the store helper and with it `helper_mark_tbs_as_dirty`. The +11–20 %
    reported for it were real on arm64 hosts without topic 8 (with topic 8: +4 % on the hub workload).
  - **Topics 1, 2, 3, 5, 7, 9, 13 and 14 count clearly on x86-64 too**; 4, 10 and 11 are small there and not
    yet separated from the noise of `master` on that host.
- **Linux arm64:** only in a VM on the same M1; see "Results" (all fourteen: HiFive 2.23×, Zedboard 1.88×,
  Cortex-A53 boot 1.63×, MPU workload 1.43×, Cortex-A9 compute 1.47×; 6.0× and 4.2× for the last two as single
  machines with the opt-in of topic 2).
- Without any opt-in the BLE pair still gains only 1.04× on `master`.
- **RISC-V `sfence.vma`/ASID flushes: not worth doing.** After topic 9 they are 1 % of the flushes of the HiFive
  boot, and `memset` from `tlb_flush` is 0.3 % of its samples.
- **Remaining "mvp" parts of the aarch64 backend:** the optional operations (`not`, `neg`, `ext`, `rot`, ...) were
  implemented and are **not measurably faster**; dropped (see "Tried and rejected").
- **Hand-offs between CPU threads and the time source in the default mode:** not changed. For one CPU topic 2
  already removes them (opt-in). Spinning before blocking helps some multi-machine set-ups a lot and others not
  at all, keeps a core busy, and goes against a recent upstream decision; documented as an experiment only.
- Block preparation is still a helper call per block, and returning to the main loop for every indirect or
  cross-page jump is 6–7 % of the samples for two workloads; see "Open hot spots".

Needs your decision:

1. **Whether to propose the opt-ins as defaults.** *Topic 2: decided on 2026-12-01, it is the default on
   `topic/integration` (commit on `topic/time-source-thread-default`); topic 5 stays opt-in.* Topic 2 is safe by construction (it falls back to the CPU thread
   whenever it cannot prove the thread is parked) but changes which thread runs CPU code; I kept it opt-in.
   Topic 5 changes how fast host input is seen (≤ `IdleQuantum`) and the number of sync points.
2. **Order of the PRs.** 1 → 2 → 5 are stacked (2 uses `MonitorCondition.HasWaiters` from 1); 3, 4, 6, 7 and the
   tlib part of 5 are independent, and so are 8, 9 and 10. Topic 5 needs the tlib export merged first to have any
   effect. My suggestion: start with the small, host-independent tlib fixes — 9 (RISC-V, comes with a test), 10 and
   6 (one commit each) —, then 8 (the largest gain, but arm64 hosts only and the most code to review), 7, 3, 4,
   then the time-framework series.
3. **The upstream regression** on `master` for small quanta (BLE pair 3.80 on 1.17.0 → 0.92; commit 8a9ad433d)
   is worth reporting on its own, and so is the **race when single-stepping several CPUs under serial execution**
   (`hst-delayed-cpu-registration` hangs in 13 of 15 runs on pristine `master` with serial execution forced).
4. **The forks are public** (`dwzg/renode`, `dwzg/renode-infrastructure`, `dwzg/tlib`); GitHub has no private forks
   of public repositories, so everything pushed is visible.
5. Commit messages have no `[#NNNN]` issue numbers yet (they need the upstream issues), and the CLA is yours to sign.
6. **Which quantum is the reference for the BLE workload.** The task says 20 µs; with the public Zephyr samples
   the BLE link only comes up at 10 µs (also on pristine `master`), so at 20 µs the pair merely scans/advertises.
   Both are measured and both gain about the same (10× inline; 55× / 94× with the idle quantum). If your own
   firmware links at 20 µs, a run of `tools/perf/suite.sh w1-quick` with it would be the number to quote upstream.
7. New commits made in this session carry `Co-Authored-By` / `Claude-Session` trailers (the Robot tests and the
   `perf/benchmarks` commits, topics 6 to 10); the commits of topics 1–5 do not. Strip or add as you prefer before
   proposing.
8. **Commit identity.** Git has no `user.name`/`user.email` configured on this machine, so every commit on the
   topic branches carries the automatically derived `<login>@<hostname>` address — already pushed to the public
   forks. Before proposing anything, set the identity you want (it must match the CLA) and let me rewrite the
   authors, or do it with `git rebase --exec 'git commit --amend --reset-author --no-edit'`.
9. **Topic 8: keep arm64 hosts as they are, or match x86-64 hosts?** For guests with the old atomics (32-bit Arm,
   ...) on machines with several cores, the store helper cancels the reservations other cores hold on the written
   address. The i386 backend skips the helper on a TLB hit; the aarch64 backend never did, because it had no fast
   path. I kept the stricter behaviour: on such machines stores still call the helper, only loads use the inline
   lookup. Dropping that is a one-line change and makes the two hosts behave the same. **I could not measure what it
   costs:** none of my workloads is a multi-core 32-bit Arm machine running software (the Zedboard platform has one
   Cortex-A9, so it is not affected: 0.853 ± 0.012 with the gate, 0.846 ± 0.018 without). Proposal 8 describes both.
10. **The bug in the i386 backend is real (shown on H3 on 2026-12-02) and has a fix candidate: proposal 15.** On
    x86-64 hosts an 8-byte access at an address ≡ 4 (mod 8) skips the PMP/MPU check and the alignment trap on a
    page with a region boundary; four of the seven cases of the new RISC-V test fail on pristine `master` there
    and pass on arm64. The fix (move `TLB_ONE_SHOT` from bit 2 to bit 7) is verified on arm64 and, at your suggestion,
    with the i386 backend under Rosetta, because H3 went down while the test ran there (unrelated to the test,
    you told me); a run on real x86-64 hardware is the last confirmation still missing. It is a
    correctness fix, not a performance change, so it is your call whether it belongs to this series or is
    reported on its own; I would report it on its own, first.
11. **Topic 9, first commit (MPP):** correct by my reading of the specification and of `get_physical_address` /
    `pmp.c`, but its gain alone is within noise (it removes 2.5 % of the flushes). It is separate from the SUM
    commit so that upstream can take or drop it.
12. **x86-64: done on real hardware** (H3, the Ryzen 9 5950X you provided on 2026-12-02): bit-identity, tests and
    timings for the full stack and for each topic alone are in "Results". The numbers in the proposals are still
    the M1 ones; for the PR texts I would quote both hosts, and for topics 8 and 12 say "arm64 hosts only".
13. **Topic 2 as the default: done** (you asked for it on 2026-12-01). It is a separate commit, so upstream can
    take topic 2 with or without it. With it nothing changed in the results: all 14 configurations bit-identical,
    unit tests and Robot suites as before (see the log). What to tell upstream is in proposal 2.
14. **One thing for upstream that is not a performance change** (text in "Open hot spots"): the
    executed-instructions count of a guest depends on when the translation cache is flushed, so results differ
    between hosts and between versions that generate code of a different size.

## Hosts

| Host | CPU | OS | Runtime | Use |
|---|---|---|---|---|
| H1 `mac` | Apple M1 (4 P + 4 E cores), 16 GB, fanless MacBook Air | macOS 27.0 arm64, native | .NET SDK 8.0.428 (`~/.dotnet`) | primary timing |
| H2 `vm` | same M1, OrbStack VM, 7 vCPUs, 8 GB | Ubuntu 24.04 arm64, kernel 7.0 (OrbStack) | .NET 8.0.34 (Ubuntu package) | `perf` profiling, secondary timing |
| H1 `mac`, `master` | same | same | .NET SDK 10.0.404 (`master` targets `net10.0`) | timing on `master` |
| H3 `x86` | AMD Ryzen 9 5950X (16 cores / 32 threads, two L3 groups of 8 cores), 62 GiB; boost and SMT on, `amd-pstate-epp` with governor and energy preference `performance` | CachyOS (rolling), kernel 7.3.6-cachyos, GCC 16.2.1, CMake 4.5.1, Python 3.14 | .NET SDK 10.0 (`dotnet-install.sh`, in `~/renode-perf/dotnet`) | timing and tests on x86-64 since 2026-12-02; driven from H1 over SSH (`h3/*.sh` next to this checkout, runs inside `tmux`) |

H2 has no hardware PMU counters (`perf` works with `cpu-clock` sampling only).
H3 is a desktop that is also used for other things: I check the load before every measurement and run nothing
else of mine at the same time. Its `perf` has hardware counters. Tests that need a TAP interface are excluded
there (`--exclude tap`): Renode asks for root rights through `pkexec`, which waits for a password in a dialog.

## Method

- Benchmark client: [`tools/perf/renode_bench.py`](tools/perf/renode_bench.py). Starts a fresh Renode per run
  (`--disable-gui --plain -P <port>`), drives the monitor over the socket, loads the workload, sets
  `emulation SetAdvanceImmediately true`, runs a warm-up with `emulation RunFor`, then measures one more
  `emulation RunFor` of a fixed virtual interval. **Capacity = virtual seconds / wall seconds** of that command.
  Every run executes exactly the same virtual work (same segment of the guest's execution).
  A `--mode sample` variant reads `machine ElapsedVirtualTime` over a wall-clock window instead.
- Builds are interleaved A B B A A B … so slow host drift spreads evenly. Results: mean ± sample standard deviation,
  n ≥ 3 (usually 6). A change counts only when the difference of means exceeds the larger standard deviation.
- **Warm-up matters more than anything else**: .NET tiered compilation needs several wall seconds; capacity of W1a
  per 2 s virtual segment from reset is 1.5, 2.1, 2.3, 3.7, 3.7 … (v1.17.0). The suite
  ([`tools/perf/suite.sh`](tools/perf/suite.sh)) warms up for 12 s virtual (W1) or 6 s (W2/W3) **and** at least 8 s
  of wall time; fast configurations pass the virtual warm-up in about a second. Boot-type workloads (W3 Linux, W4)
  are measured from reset on purpose. Numbers in the log before "22:10" used a 0.5 s warm-up and under-report
  steady state.
- Determinism: [`tools/perf/determinism.py`](tools/perf/determinism.py) compares UART output, executed instructions
  and PC of every CPU and a SHA-256 of RAM at a fixed virtual time. Always with `emulation SetSeed`: pristine Renode
  is not reproducible run to run otherwise, and never for multi-CPU machines in parallel execution.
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

W1 settings: `emulation SetGlobalSerialExecution true`, `emulation SetGlobalQuantum "0.00002"` (20 µs), `"0.0001"`
(100 µs) or `"0.00001"` (10 µs, suite `w1-live`: the only one of the three at which the BLE link is established),
warm-up ≥ 12 s virtual and ≥ 8 s wall, measured 8 s virtual.

## Results

Capacity = virtual seconds per wall second, mean ± sample sd, interleaved runs. H1 = Apple M1, native macOS.
"all topics" = every proposal applied, no option enabled. "inline" = `emulation SetGlobalSerialExecutionOnTimeSourceThread true`.
"idle" = inline + `emulation SetGlobalIdleQuantum`. Raw data: [`perf-results/`](perf-results).

### Upstream `master` (renode 71b928b3, infrastructure 55ef62e4e, tlib c9eea673), H1, .NET 10

Steady state (W1: ≥ 12 s virtual and ≥ 8 s wall warm-up; W2/W3: ≥ 6 s virtual and ≥ 8 s wall), n=6:

| Workload | `master` | all topics | inline | idle 1 ms | idle 10 ms |
|---|---|---|---|---|---|
| W1a BLE pair, serial, **10 µs (live link)** | 0.466 ± 0.003 | 0.484 ± 0.001 (1.04×) | 4.91 ± 0.04 (**10.5×**) | 43.9 ± 0.9 (**94×**) | 49.6 ± 0.6 (107×) |
| W1a BLE pair, serial, 20 µs | 0.915 ± 0.004 | 0.952 ± 0.003 (1.04×) | 9.12 ± 0.27 (**10×**) | 50.7 ± 0.9 (**55×**) | 58.4 ± 1.4 (64×) |
| W1a BLE pair, serial, 100 µs | 4.36 ± 0.10 | 4.23 ± 0.10 | 30.0 ± 0.4 (6.9×) | 56.4 ± 1.2 (13×) | 63.2 ± 4.1 |
| W1s central alone, 20 µs | 3.35 ± 0.98 | 7.86 ± 0.49 | 18.4 ± 0.1 (5.5×) | 142 ± 1 (42×) | 160 ± 19 |
| W1s peripheral alone, 20 µs | 5.20 ± 1.37 | 8.13 ± 0.53 | 17.6 ± 0.1 (3.4×) | 99.5 ± 0.9 (19×) | 112 ± 2 |
| W1b nRF52840 + STM32H753 hub, 20 µs | 0.266 ± 0.002 | 0.266 ± 0.004 | 0.371 ± 0.005 (1.40×) | 0.371 ± 0.002 | 0.365 ± 0.005 |
| W2 MPU, Zephyr-style | 2.12 ± 0.01 | 2.49 ± 0.01 (1.17×) | 3.39 ± 0.01 (1.60×) | 3.35 ± 0.00 | – |
| W2 MPU, FreeRTOS-MPU-style | 2.32 ± 0.01 | 2.70 ± 0.01 (1.16×) | 3.84 ± 0.01 (1.66×) | 3.79 ± 0.01 | – |
| W3 Cortex-A9, PMU off | 1.92 ± 0.11 | 2.18 ± 0.09 (1.14×) | 2.93 ± 0.01 (1.53×) | 2.90 ± 0.01 | – |
| W3 Cortex-A9, PMU counters on | 1.90 ± 0.11 | 2.08 ± 0.06 (1.10×) | 2.78 ± 0.01 (1.46×) | 2.76 ± 0.00 | – |
| W3 Cortex-A9, PMU + overflow IRQs | 1.75 ± 0.02 | 1.81 ± 0.00 (1.04×) | 2.28 ± 0.00 (1.31×) | 2.23 ± 0.07 | – |

From reset (boot-type, no warm-up by design), n=4:

| Workload | `master` | all topics | inline | idle 1 ms | idle 10 ms |
|---|---|---|---|---|---|
| W3 Cortex-A53 Linux boot to login (2 s virtual, 4 CPUs, parallel) | 0.306 ± 0.006 | 0.306 ± 0.004 | 0.310 ± 0.006 | 0.304 ± 0.009 | – |
| W4 nRF52840 Zephyr shell (3 s) | 6.55 ± 0.88 | 12.6 ± 1.8 (1.8×) | 21.4 ± 0.2 (3.3×) | 42.8 ± 0.4 (6.5×) | 48.9 ± 0.1 |
| W4 Zedboard Linux (3 s) | 0.451 ± 0.006 | 0.462 ± 0.001 (1.04×) | 0.499 ± 0.006 (1.11×) | 0.501 ± 0.004 | 0.498 ± 0.001 |
| W4 HiFive Unleashed Linux (3 s) | 0.281 ± 0.018 | 0.299 ± 0.007 | 0.306 ± 0.011 | 0.293 ± 0.007 | 0.303 ± 0.011 |

Topic 6 (tlib `topic/mark-tbs-dirty-walk`) on top of all of the above, no option enabled except inline for the
hub (n=6; A53 n=4):

| Workload | before | after | |
|---|---|---|---|
| W4 Zedboard Linux (3 s) | 0.474 ± 0.001 | 0.570 ± 0.009 | **1.20×** |
| W3 Cortex-A53 Linux boot (2 s, 4 CPUs) | 0.314 ± 0.007 | 0.358 ± 0.006 | **1.14×** |
| W4 HiFive Unleashed Linux (3 s) | 0.306 ± 0.008 | 0.340 ± 0.015 | 1.11× |
| W1b nRF52840 + STM32H753 hub, 20 µs, inline | 0.372 ± 0.004 | 0.437 ± 0.004 | **1.17×** |
| W2 MPU, Zephyr-style / FreeRTOS-MPU-style | 2.50 ± 0.01 / 2.71 ± 0.02 | 2.57 ± 0.01 / 2.78 ± 0.01 | 1.03× |
| W3 Cortex-A9, PMU off / on / + IRQs | 2.18 ± 0.09 / 2.10 ± 0.05 / 1.79 ± 0.04 | 2.21 ± 0.01 / 2.12 ± 0.01 / 1.82 ± 0.00 | +1–2 %, within noise |
| W4 nRF52840 Zephyr shell (3 s) | 13.9 ± 0.6 | 13.1 ± 1.0 | within noise |

Topic 7 (infrastructure `topic/bus-access-allocations`) on top of that, and the total against pristine `master`
(n=6; A53 n=4; no option enabled unless noted):

| Workload | `master` | topics 1–6 | topics 1–7 | total |
|---|---|---|---|---|
| W1b nRF52840 + STM32H753 hub, 20 µs, inline | 0.264 ± 0.001 | 0.439 ± 0.006 | 0.572 ± 0.010 | **2.17×** |
| W1b hub, 20 µs, no option | 0.266 ± 0.001 | – | 0.356 ± 0.004 | 1.34× |
| W4 Zedboard Linux (3 s) | 0.449 ± 0.005 | 0.563 ± 0.008 | 0.572 ± 0.009 | **1.27×** |
| W3 Cortex-A53 Linux boot (2 s, 4 CPUs) | 0.301 ± 0.004 | 0.354 ± 0.007 | 0.360 ± 0.020 | 1.20× |
| W4 HiFive Unleashed Linux (3 s) | 0.296 ± 0.011 | 0.348 ± 0.015 | 0.338 ± 0.018 | 1.14× |
| W4 nRF52840 Zephyr shell (3 s) | 6.76 ± 0.97 | 14.8 ± 1.7 | 15.2 ± 0.9 | 2.2× |
| W2 MPU, Zephyr-style | 2.11 ± 0.01 | 2.57 ± 0.01 | 2.61 ± 0.01 | 1.24× |
| W2 MPU, FreeRTOS-MPU-style | 2.28 ± 0.02 | 2.78 ± 0.01 | 2.81 ± 0.01 | 1.23× |
| W3 Cortex-A9, PMU off / on / + IRQs | 1.92 / 1.91 / 1.75 | 2.21 / 2.12 / 1.82 | 2.21 / 2.10 / 1.82 | 1.15× / 1.10× / 1.04× |

Topic 7 step by step on the hub (inline; each step against the previous one, n=6): registers + tag search +
thread-local 0.437 → 0.488 (+11.6 %, allocations 1698 → 864 MB per virtual second); pause-guard marker +2.7 %
(747 MB); range collection +4.4 % (122 MB); locked-range fast path and one dictionary lookup less +13.2 %.

(Single machines run in the default parallel mode; inline applies to a single sink. The W1 "all topics" column is
from the first run of the suite, the other columns from the second run with the wall-clock warm-up.)

**The 20 µs BLE rows are not a live link.** At a 20 µs quantum the peripheral never sees the connection request —
on pristine `master` as well, serial or parallel; the upstream demo sets 10 µs and says the BLE stack requires it.
The central reports `Connected`, the peripheral keeps advertising, no notifications flow. Those rows therefore
measure a scanning/advertising pair (what was specified: serial, 20 µs), the 10 µs row a connected pair exchanging
heart-rate notifications (14.2 M + 14.5 M instructions in 20 virtual seconds, i.e. the CPUs are idle > 99 % of the
time either way). Results are bit-identical to pristine `master` in both cases.

`master` regressed against 1.17.0 for W1a on this host (0.92 vs 3.80): `MonitorCondition` waiters now block
(`Monitor.Wait`) after a short spin instead of spinning with `SemaphoreSlim` (8a9ad433d, "Block instead of yielding on
a loaded host"), so every hand-off is a kernel wake-up.

### Topic 2 as the default (H1, n=6)

No option set in any column. "topics 1–14" is tlib `cbc8e944` with infrastructure `9b77cec54`; "default on" adds
the one commit that makes `ExecuteSinksOnTimeSourceThread` true by default (infrastructure `e21fa3e40`). Raw data:
`perf-results/h1-master-final5.jsonl`.

| Workload | `master` | topics 1–14 | default on |
|---|---|---|---|
| W2 MPU, Zephyr-style | 2.063 ± 0.021 | 3.777 ± 0.015 (1.83×) | 6.206 ± 0.033 (**3.01×**) |
| W2 MPU, FreeRTOS-MPU-style | 2.249 ± 0.017 | 4.256 ± 0.031 (1.89×) | 7.806 ± 0.044 (**3.47×**) |
| W3 Cortex-A9, PMU off ¹ | 1.944 | 3.388 (1.74×) | 5.400 (**2.78×**) |
| W3 Cortex-A9, PMU on ¹ | 1.939 | 3.323 (1.71×) | 5.259 (2.71×) |
| W3 Cortex-A9, PMU on + overflow IRQs ¹ | 1.737 | 2.732 (1.57×) | 3.909 (2.25×) |
| W4 Zedboard Linux, first 3 s | 0.437 ± 0.005 | 1.071 ± 0.011 (2.45×) | 1.244 ± 0.043 (**2.84×**) |
| W4 Zedboard Linux, seconds 4 to 8 | 1.725 ± 0.013 | 3.598 ± 0.056 (2.09×) | 4.563 ± 0.138 (**2.65×**) |
| W4 nRF52840 Zephyr shell | 7.30 ± 0.37 | 13.0 ± 3.0 (1.78×) | 20.98 ± 0.08 (**2.88×**) |
| W1b nRF52840 + STM32H753 hub, serial, 20 µs | 0.262 ± 0.003 | 0.392 ± 0.004 (1.50×) | 0.729 ± 0.008 (**2.79×**) |
| W1a BLE pair, serial, 20 µs | 0.903 ± 0.005 | 0.951 ± 0.001 (1.05×) | 9.360 ± 0.062 (**10.4×**) |
| W1a BLE pair, serial, 10 µs (live link) | 0.461 ± 0.003 | 0.480 ± 0.001 (1.04×) | 4.953 ± 0.045 (**10.7×**) |
| W1a BLE pair, parallel, default quantum | 6.10 ± 0.21 | 11.7 ± 1.4 (1.92×) | 14.7 ± 1.7 (2.41×; within noise of the previous column) |
| W4 HiFive Unleashed Linux (5 harts in parallel) | 0.293 ± 0.011 | 0.712 ± 0.031 (2.43×) | 0.713 ± 0.049 (not affected) |
| W3 Cortex-A53 SMP Linux boot (4 cores in parallel) | 0.304 ± 0.009 | 0.547 ± 0.026 (1.80×) | 0.580 ± 0.008 (1.91×; within noise of the previous column) |

¹ Medians of six runs (means: 1.944 ± 0.007 / 3.322 ± 0.160 / 5.263 ± 0.336; 1.939 ± 0.008 / 3.321 ± 0.016 /
5.259 ± 0.009; 1.731 ± 0.027 / 2.685 ± 0.130 / 3.716 ± 0.350).

The default only acts where one CPU executes at a time anyway: serial execution, and a time source with a single
CPU. Machines with several CPUs in parallel execution keep one thread per CPU.

### Topic 14 on top of the thirteen (H1, n=6)

Raw data: `perf-results/h1-master-topic14.jsonl`. "before" is the "all" column of the next table (tlib `292abc36`),
"after" adds topic 14 (tlib `topic/integration` `cbc8e944`).

| Workload | before | after | |
|---|---|---|---|
| Zedboard Linux, first 3 s | 0.999 ± 0.030 | 1.074 ± 0.023 | 1.08× (**2.42×** of pristine `master`, 0.445) |
| Zedboard Linux, seconds 4 to 8 | 3.038 ± 0.020 | 3.528 ± 0.056 | **1.16×** |
| the same, inline (topic 2) | 3.719 ± 0.027 | 4.597 ± 0.138 | **1.24×** |
| W3 Cortex-A9, PMU off | 3.382 ± 0.012 | 3.392 ± 0.012 | no change |
| W2 MPU, Zephyr-style | 3.791 ± 0.020 | 3.794 ± 0.017 | no change |

The other workloads are not 32-bit Arm A-profile guests with domains and are not affected.

### All thirteen topics (H1, upstream `master`, n=6)

"topics 1–10" is the stack of the morning of day 3, "all" adds topics 11, 12 and 13 (tlib `topic/integration`
`292abc36`). No option enabled unless the row says "inline". Linux boots from reset (first 3 s, Cortex-A53 first
2 s). Raw data: `perf-results/h1-master-final3.jsonl`; step by step: `perf-results/h1-master-steps3.jsonl` (table
in the log, day 3, afternoon).

| Workload | `master` | topics 1–10 | all |
|---|---|---|---|
| W4 HiFive Unleashed Linux | 0.291 ± 0.013 | 0.686 ± 0.051 (2.36×) | 0.728 ± 0.040 (**2.51×**; the last step is within noise) |
| W4 Zedboard Linux | 0.445 ± 0.001 | 0.848 ± 0.029 (1.91×) | 0.999 ± 0.041 (**2.25×**) |
| W3 Cortex-A53 SMP Linux boot | 0.309 ± 0.014 | 0.507 ± 0.035 (1.64×) | 0.553 ± 0.017 (**1.79×**) |
| W2 MPU, Zephyr-style | 2.078 ± 0.009 | 3.043 ± 0.017 (1.46×) | 3.803 ± 0.018 (**1.83×**) |
| W2 MPU, FreeRTOS-MPU-style | 2.252 ± 0.012 | 3.334 ± 0.019 (1.48×) | 4.287 ± 0.047 (**1.90×**) |
| W3 Cortex-A9, PMU off ¹ | 1.965 | 2.680 (1.36×) | 3.407 (**1.73×**) |
| W3 Cortex-A9, PMU on ¹ | 1.939 | 2.596 (1.34×) | 3.333 (1.72×) |
| W3 Cortex-A9, PMU on + overflow IRQs ¹ | 1.735 | 2.269 (1.31×) | 2.758 (1.59×) |
| W1b nRF52840 + STM32H753 hub, serial, 20 µs | 0.263 ± 0.002 | 0.393 ± 0.004 (1.50×) | 0.407 ± 0.008 (1.55×) |
| W1b the same, inline | 0.264 ± 0.002 (no option) | 0.695 ± 0.014 (2.63×) | 0.713 ± 0.008 (**2.70×**) |
| W1a BLE pair, serial, 10 µs (live link), inline | 0.461 ± 0.002 (no option) | 4.885 ± 0.058 (10.6×) | 4.926 ± 0.075 (10.7×) |
| W4 nRF52840 Zephyr shell | 7.24 ± 0.36 | 10.6 ± 0.9 | 11.5 ± 1.2 (noise between the last two) |

¹ Medians of six runs: the workload has an occasional slow run (means: 1.962 ± 0.006 / 2.678 ± 0.008 /
3.348 ± 0.159; 1.937 ± 0.027 / 2.594 ± 0.018 / 3.282 ± 0.126; 1.734 ± 0.003 / 2.199 ± 0.176 / 2.749 ± 0.027).

**One machine with one CPU and "inline"** (`emulation SetGlobalSerialExecutionOnTimeSourceThread true`, no other
option; topics 1–10 → all): W2 Zephyr-style 4.555 ± 0.010 → 6.270 ± 0.036 (1.38×), Cortex-A9 with the PMU off
3.826 ± 0.005 → 5.413 ± 0.011 (1.41×), Zedboard Linux 0.979 ± 0.007 → 1.175 ± 0.030 (1.20×). Against pristine
`master` in its default mode that is **3.02×, 2.76× and 2.64×**: the hand-off between the CPU thread and the time
source costs a single-CPU machine about 40 % of its capacity (see the log, day 3, 16:05).

### All ten topics (H1, upstream `master`, n=6)

"topics 1–7" is the stack of day 2, "all" adds topics 8, 9 and 10 (tlib `topic/integration` `737a5785`; measured
as `bfd3c3ea`, which differs from it only in line breaks, see the log). No option enabled unless the
row says "inline". Linux boots from reset (first 3 s, Cortex-A53 first 2 s). Raw data:
`perf-results/h1-master-final2.jsonl`.

| Workload | `master` | topics 1–7 | all |
|---|---|---|---|
| W4 HiFive Unleashed Linux | 0.294 ± 0.014 | 0.355 ± 0.018 (1.21×) | 0.661 ± 0.055 (**2.25×**) |
| W4 Zedboard Linux | 0.442 ± 0.003 | 0.563 ± 0.007 (1.27×) | 0.849 ± 0.027 (**1.92×**) |
| W3 Cortex-A53 SMP Linux boot | 0.299 ± 0.009 | 0.373 ± 0.021 (1.25×) | 0.518 ± 0.023 (**1.73×**) |
| W2 MPU, Zephyr-style | 2.062 ± 0.020 | 2.573 ± 0.010 (1.25×) | 3.042 ± 0.013 (1.48×) |
| W2 MPU, FreeRTOS-MPU-style | 2.248 ± 0.020 | 2.774 ± 0.008 (1.23×) | 3.290 ± 0.044 (1.46×) |
| W3 Cortex-A9, PMU off | 1.936 ± 0.017 | 2.192 ± 0.012 (1.13×) | 2.644 ± 0.015 (1.37×) |
| W3 Cortex-A9, PMU on | 1.937 ± 0.006 | 2.080 ± 0.050 (1.07×) | 2.505 ± 0.190 (1.29×) |
| W3 Cortex-A9, PMU on + overflow IRQs | 1.731 ± 0.005 | 1.798 ± 0.007 (1.04×) | 2.267 ± 0.004 (1.31×) |
| W1b nRF52840 + STM32H753 hub, serial, 20 µs | 0.262 ± 0.003 | 0.349 ± 0.002 (1.33×) | 0.388 ± 0.005 (1.48×) |
| W1b the same, inline | 0.261 ± 0.002 (no option) | 0.581 ± 0.006 (2.23×) | 0.705 ± 0.005 (**2.70×**) |
| W1a BLE pair, serial, 10 µs (live link) | 0.460 ± 0.002 | 0.480 ± 0.001 (1.04×) | 0.480 ± 0.001 (1.04×) |
| W1a the same, inline | 0.458 ± 0.004 (no option) | 4.865 ± 0.056 (10.6×) | 4.914 ± 0.068 (10.7×) |
| W4 nRF52840 Zephyr shell | 6.75 ± 0.78 | 10.6 ± 1.2 | 11.2 ± 1.1 (noise between the last two) |

Single machines with serial execution and "inline" (topics 1–7 → all): W2 Zephyr-style 3.582 ± 0.012 → 4.544 ± 0.027
(1.27×), Cortex-A9 with the PMU off 2.939 ± 0.011 → 3.841 ± 0.011 (1.31×).

The BLE pair is idle more than 99 % of the time, so cheaper guest code changes nothing there; its gain is in
topics 2 and 5.

### Topics 8–10 step by step (H1, upstream `master` with topics 1–7 as the base, n=6)

No option enabled except "inline" for the hub. Each column adds commits to the one on its left; Linux boots from
reset (first 3 s, Cortex-A53 first 2 s), the others at steady state. Raw data: `perf-results/h1-master-a64-steps.jsonl`.

| Workload | topics 1–7 | + immediates (8.1) | + load/store offsets (8.2) | + immediate operands (8.3–8.6) | + inline TLB lookup (8.7) | + callee-saved (rejected) | + `save_globals` (10) | + RISC-V MPP (9.1) | + RISC-V SUM (9.2) |
|---|---|---|---|---|---|---|---|---|---|
| HiFive Unleashed Linux | 0.357 ± 0.021 | 0.367 ± 0.031 | 0.490 ± 0.254 ¹ | 0.397 ± 0.024 | 0.514 ± 0.039 | 0.533 ± 0.025 | 0.540 ± 0.032 | 0.553 ± 0.041 | **0.701 ± 0.058 (1.96×)** |
| Zedboard Linux | 0.560 ± 0.007 | 0.590 ± 0.014 | 0.629 ± 0.016 | 0.645 ± 0.013 | 0.808 ± 0.026 | 0.835 ± 0.026 | 0.867 ± 0.035 | 0.884 ± 0.016 ² | 0.876 ± 0.025 ² (1.56×) |
| Cortex-A53 SMP Linux boot | 0.369 ± 0.009 | 0.389 ± 0.018 | 0.415 ± 0.020 | 0.429 ± 0.033 | 0.484 ± 0.020 | 0.464 ± 0.018 | 0.518 ± 0.022 | 0.521 ± 0.016 ² | 0.513 ± 0.024 ² (1.39×) |
| W2 MPU, Zephyr-style | 2.582 ± 0.012 | 2.738 ± 0.007 | 2.902 ± 0.010 | 2.924 ± 0.006 | 3.036 ± 0.009 | 3.011 ± 0.008 | 3.004 ± 0.010 | 3.011 ± 0.009 ² | 3.014 ± 0.010 ² (1.17×) |
| W3 Cortex-A9, PMU off ³ | 2.124 ± 0.107 | 2.310 ± 0.137 | 2.618 ± 0.008 | 2.597 ± 0.165 | 2.499 ± 0.247 | 2.649 ± 0.005 | 2.662 ± 0.012 | 2.660 ± 0.011 ² | 2.649 ± 0.018 ² (1.25×) |
| W1b nRF52840 + STM32H753 hub, 20 µs, inline | 0.579 ± 0.007 | 0.585 ± 0.014 | 0.611 ± 0.013 | 0.603 ± 0.019 | 0.698 ± 0.013 | 0.699 ± 0.014 | 0.705 ± 0.015 | 0.707 ± 0.014 ² | 0.700 ± 0.017 ² (1.21×) |

¹ One of the six runs gave 1.006, the other five 0.387 ± 0.026 (median of all six: 0.400). Not reproduced; I have no
explanation.
² Same code as the column to the left for this guest (the RISC-V commits don't touch it): the differences between
these columns show the noise of the workload.
³ The PMU workload has an occasional slow run (2.0–2.3 instead of 2.6) in several columns, as it has on pristine
`master`. Medians: 2.19, 2.37, 2.62, 2.66, 2.66, 2.65, 2.66, 2.66, 2.65.

What beats the noise, per step:

- **Immediates (8.1):** W2 +6.0 %, Zedboard +5.3 %, Cortex-A53 +5.5 %, PMU +8 % (medians).
- **Load/store offsets (8.2):** W2 +6.0 %, PMU +10 %, Zedboard +6.7 %, Cortex-A53 +6.8 %, hub +4.5 %.
- **Immediate operands (8.3–8.6, four commits):** W2 +0.8 % (2.902 ± 0.010 → 2.924 ± 0.006) and PMU +1.7 %
  (median); within noise on the others. Commits 8.3–8.5 are also what the TLB lookup of 8.7 is built from.
- **Inline TLB lookup (8.7):** Zedboard +25 %, HiFive +30 %, hub +16 %, Cortex-A53 +13 %, W2 +3.8 %.
- **Callee-saved registers: rejected** (W2 −0.8 %; everything else within noise), see "Tried and rejected". The
  three columns to its right were measured with it; the final build is without it.
- **`save_globals` (10):** only matters where code is translated: Cortex-A53 boot +11.7 % (0.464 ± 0.018 →
  0.518 ± 0.022; the three columns with identical code average 0.517, n=18), Zedboard +3.8 % (identical-code
  average 0.876 vs 0.835, +4.9 %); nothing at steady state (W2, PMU, hub).
- **RISC-V MPP (9.1):** HiFive 0.540 ± 0.032 → 0.553 ± 0.041: **within noise** on its own (it removes 2.5 % of the
  flushes).
- **RISC-V SUM (9.2):** HiFive 0.553 ± 0.041 → 0.701 ± 0.058 (+27 %).

### v1.17.0, H1, .NET 8 (steady state, n=6)

| Workload | v1.17.0 | all topics | inline |
|---|---|---|---|
| W1a BLE pair, serial, 20 µs | 3.80 ± 0.06 | 4.61 ± 0.07 (1.21×) | 8.22 ± 0.16 (**2.17×**) |
| W1a BLE pair, serial, 100 µs | 11.9 ± 2.1 | 12.5 ± 1.5 | 13.8 ± 3.2 (noise) |
| W1s central alone, 20 µs | 7.88 ± 0.15 | 9.73 ± 0.13 (1.24×) | 15.9 ± 2.5 (2.0×) |
| W1s peripheral alone, 20 µs | 7.72 ± 0.11 | 9.59 ± 0.10 (1.24×) | 16.0 ± 0.6 (2.1×) |
| W1b nRF52840 + STM32H753 hub, 20 µs | 0.226 ± 0.001 | 0.230 ± 0.002 | 0.312 ± 0.002 (1.38×) |
| W2 MPU, Zephyr-style | 2.40 ± 0.00 | 2.67 ± 0.01 (1.11×) | 3.44 ± 0.01 (1.44×) |
| W2 MPU, FreeRTOS-MPU-style | 2.56 ± 0.01 | 3.10 ± 0.02 (1.21×) | 3.74 ± 0.01 (1.46×) |
| W3 Cortex-A9, PMU off / on / + IRQs | 2.10 / 2.09 / 1.85 | 2.34 / 2.32 / 1.90 | 2.87 / 2.76 / 2.30 |

(On 1.17.0 the inline columns for single machines were measured with serial execution set; the idle quantum was
developed on `master` only.)

### Linux arm64 (H2, OrbStack VM on the same M1), upstream `master`, .NET 10

Same builds, same method (steady state, n=6; W4 from reset, n=4). A VM on the same CPU, not an independent machine:
thread wake-ups are much more expensive here than on native macOS, so the unchanged code is slower and the gain from
not handing over between threads is larger.

| Workload | `master` | all topics | inline | idle 1 ms |
|---|---|---|---|---|
| W1a BLE pair, serial, 20 µs | 0.294 ± 0.006 | 0.317 ± 0.002 (1.08×) | 13.7 ± 1.1 (**47×**) | 57.7 ± 1.3 (196×) |
| W1a BLE pair, serial, 100 µs | 1.42 ± 0.02 | 1.53 ± 0.01 (1.08×) | 40.0 ± 2.1 (28×) | 64.4 ± 1.6 (45×) |
| W1s central alone, 20 µs | 0.96 ± 0.08 | 1.59 ± 0.11 (1.66×) | 27.9 ± 1.8 (29×) | 171 ± 8 |
| W1s peripheral alone, 20 µs | 1.20 ± 0.16 | 2.48 ± 0.32 (2.06×) | 25.5 ± 1.9 (21×) | 110 ± 7 |
| W1b nRF52840 + STM32H753 hub, 20 µs | 0.154 ± 0.002 | 0.158 ± 0.003 (1.03×) | 0.348 ± 0.013 (**2.27×**) | 0.357 ± 0.004 |
| W2 MPU, Zephyr-style | 1.50 ± 0.02 | 1.67 ± 0.01 (1.11×) | 4.03 ± 0.06 (2.70×) | 4.03 ± 0.09 |
| W2 MPU, FreeRTOS-MPU-style | 1.56 ± 0.03 | 1.73 ± 0.01 (1.11×) | 4.57 ± 0.06 (2.93×) | 4.52 ± 0.05 |
| W4 nRF52840 Zephyr shell (3 s) | 2.37 ± 0.21 | 5.25 ± 1.75 (2.2×) | 18.4 ± 2.0 (7.8×) | 36.7 ± 0.9 (15.5×) |
| W4 Zedboard Linux (3 s) | 0.410 ± 0.005 | 0.371 ± 0.021; repeated with n=8: 0.400 ± 0.007 → 0.412 ± 0.009 (noise) | 0.490 ± 0.012 (1.19×) | 0.494 ± 0.016 |
| W4 HiFive Unleashed Linux (3 s) | 0.252 ± 0.010 | 0.262 ± 0.008 | 0.255 ± 0.007 | 0.262 ± 0.006 |

Topics 6 and 7 on H2 (n=6; "1–5" and "1–7" = topics applied, no option unless "inline"):

| Workload | `master` | 1–5 | 1–7 | 1–5 inline | 1–7 inline |
|---|---|---|---|---|---|
| W1b nRF52840 + STM32H753 hub, 20 µs | 0.155 ± 0.004 | 0.158 ± 0.003 | 0.193 ± 0.002 (1.25×) | 0.334 ± 0.014 (2.16×) | 0.533 ± 0.009 (**3.45×**) |
| W4 Zedboard Linux (3 s) | 0.397 ± 0.026 | 0.400 ± 0.030 | 0.468 ± 0.027 (1.18×) | – | – |
| W4 HiFive Unleashed Linux (3 s) | 0.258 ± 0.006 | 0.260 ± 0.007 | 0.300 ± 0.008 (1.16×) | – | – |
| W2 MPU, Zephyr-style | 1.50 ± 0.02 | 1.66 ± 0.01 | 1.72 ± 0.01 (1.14×) | – | – |
| W2 MPU, FreeRTOS-MPU-style | 1.59 ± 0.01 | 1.73 ± 0.01 | 1.78 ± 0.01 (1.12×) | – | – |
| W4 nRF52840 Zephyr shell (3 s) | 2.59 ± 0.39 | 4.61 ± 1.27 | 4.12 ± 0.97 (noise between the two) | – | – |

On Linux arm64 topics 6 and 7 together give +60 % for the register-polling guest (0.334 → 0.533 inline), more than
on macOS (+30 %): locks and thread-static accesses, which topic 7 removes from the bus path, each cost a
`_dl_tlsdesc_dynamic` call there.

All fourteen topics on H2 (n=6; tlib `cbc8e944`; "topics 1–10" is the build of the next table's "all" column; no
option unless "inline"; raw data `perf-results/h2-master-final4.jsonl`):

| Workload | `master` | topics 1–10 | all |
|---|---|---|---|
| W4 HiFive Unleashed Linux (3 s) | 0.252 ± 0.007 | 0.535 ± 0.017 (2.12×) | 0.562 ± 0.017 (**2.23×**) |
| W4 Zedboard Linux (3 s) | 0.387 ± 0.024 | 0.645 ± 0.011 (1.67×) | 0.729 ± 0.009 (**1.88×**) |
| W4 Zedboard Linux, seconds 4 to 8 | 1.249 ± 0.059 | 1.766 ± 0.074 (1.41×) | 1.994 ± 0.062 (**1.60×**) |
| W3 Cortex-A53 SMP Linux boot (2 s) | 0.264 ± 0.007 | 0.412 ± 0.016 (1.56×) | 0.430 ± 0.009 (**1.63×**) |
| W2 MPU, Zephyr-style | 1.473 ± 0.023 | 1.895 ± 0.030 (1.29×) | 2.104 ± 0.013 (1.43×) |
| W2 MPU, FreeRTOS-MPU-style | 1.547 ± 0.018 | 1.956 ± 0.012 (1.26×) | 2.179 ± 0.020 (1.41×) |
| W3 Cortex-A9, PMU off | 1.254 ± 0.018 | 1.581 ± 0.010 (1.26×) | 1.839 ± 0.015 (1.47×) |
| W3 Cortex-A9, PMU on | 1.229 ± 0.013 | 1.570 ± 0.015 (1.28×) | 1.854 ± 0.012 (1.51×) |
| W3 Cortex-A9, PMU on + overflow IRQs | 1.174 ± 0.038 | 1.400 ± 0.106 (1.19×) | 1.569 ± 0.016 (1.34×) |
| W1b nRF52840 + STM32H753 hub, serial, 20 µs, inline | 0.152 ± 0.002 (no option) | 0.630 ± 0.028 (4.15×) | 0.669 ± 0.023 (**4.41×**) |
| W2 Zephyr-style, one machine, inline | 1.467 ± 0.015 (no option) | 5.54 ± 1.06 (3.78×) ¹ | 8.815 ± 0.140 (**6.01×**) |
| W3 Cortex-A9, PMU off, one machine, inline | 1.234 ± 0.023 (no option) | 3.711 ± 0.035 (3.01×) | 5.191 ± 0.124 (**4.21×**) |
| W4 nRF52840 Zephyr shell (3 s) | 2.37 ± 0.17 | 3.41 ± 0.36 | 3.42 ± 0.27 (noise between the last two) |

¹ One of six runs gave 3.37, the others 5.97 ± 0.05.

In the VM the hand-offs between threads cost more than natively, so the code-generation topics gain less without
an option (W2 +11 % for topics 11–13 instead of +25 %) **and topic 2 gains much more: with it a single Cortex-M
machine runs at 6× the capacity of pristine `master`**. The emitter tests pass on this host (76 200 cases,
229 500 TLB lookup checks).

All ten topics on H2 (n=6; tlib `737a5785`; no option unless "inline"; raw data `perf-results/h2-master-final2.jsonl`):

| Workload | `master` | topics 1–7 | all |
|---|---|---|---|
| W4 HiFive Unleashed Linux (3 s) | 0.250 ± 0.008 | 0.284 ± 0.017 (1.14×) | 0.531 ± 0.018 (**2.12×**) |
| W4 Zedboard Linux (3 s) | 0.389 ± 0.020 | 0.476 ± 0.007 (1.22×) | 0.653 ± 0.019 (**1.68×**) |
| W3 Cortex-A53 SMP Linux boot (2 s) | 0.267 ± 0.007 | 0.305 ± 0.009 (1.14×) | 0.406 ± 0.007 (**1.52×**) |
| W2 MPU, Zephyr-style | 1.486 ± 0.017 | 1.684 ± 0.010 (1.13×) | 1.895 ± 0.013 (1.28×) |
| W2 MPU, FreeRTOS-MPU-style | 1.552 ± 0.018 | 1.746 ± 0.012 (1.13×) | 1.973 ± 0.012 (1.27×) |
| W3 Cortex-A9, PMU off | 1.256 ± 0.024 | 1.432 ± 0.023 (1.14×) | 1.659 ± 0.111 (1.32×) |
| W3 Cortex-A9, PMU on | 1.241 ± 0.009 | 1.419 ± 0.044 (1.14×) | 1.572 ± 0.021 (1.27×) |
| W3 Cortex-A9, PMU on + overflow IRQs | 1.196 ± 0.004 | 1.274 ± 0.021 (1.07×) | 1.422 ± 0.083 (1.19×) |
| W1b nRF52840 + STM32H753 hub, serial, 20 µs, inline | 0.153 ± 0.002 (no option) | 0.530 ± 0.020 (3.47×) | 0.631 ± 0.014 (**4.13×**) |
| W4 nRF52840 Zephyr shell (3 s) | 2.30 ± 0.17 | 3.43 ± 0.67 | 3.09 ± 0.21 (noise between the last two) |

The gains of topics 8–10 are smaller in the VM than natively (e.g. Zedboard +37 % instead of +51 % over topics
1–7): thread hand-offs, which they don't touch, weigh more here. The emitter tests of topic 8
(`tools/perf/aarch64_backend_test`) pass on this host too.

Earlier v1.17.0 numbers on H2 are in the log (they used the short warm-up).

### x86-64 (H3, Ryzen 9 5950X), upstream `master`, .NET 10

Measured on 2026-12-02. Same sources as on H1: `master` is renode 71b928b3 / infrastructure 55ef62e4e / tlib
c9eea673; the full stack is `topic/integration` (renode 47279c50, infrastructure e21fa3e40, tlib cbc8e944). No
option set unless the column says so. Capacity, mean ± sd, n=6, builds interleaved.

**Full stack against pristine `master`** (`perf-results/h3-master-final.jsonl`). "topics 1–14" is the same build
with `emulation SetGlobalSerialExecutionOnTimeSourceThread false`, i.e. without the new default of topic 2.
Higher is faster; the factor is against `master`.

| Workload | `master` | topics 1–14 | full stack (default on) |
|---|---|---|---|
| W2 MPU, Zephyr-style | 5.221 ± 0.250 | 8.703 ± 0.272 (1.67×) | 10.97 ± 0.19 (**2.10×**) |
| W2 MPU, FreeRTOS-MPU-style | 5.503 ± 0.741 | 9.944 ± 0.184 (1.81×) | 13.23 ± 0.07 (**2.40×**) |
| W3 Cortex-A9, PMU off | 3.921 ± 0.289 | 5.705 ± 0.053 (1.45×) | 6.614 ± 0.087 (**1.69×**) |
| W3 Cortex-A9, PMU on | 3.829 ± 0.274 | 5.578 ± 0.055 (1.46×) | 6.485 ± 0.078 (1.69×) |
| W3 Cortex-A9, PMU on + overflow IRQs | 2.711 ± 0.261 | 4.437 ± 0.157 (1.64×) | 5.022 ± 0.101 (1.85×) |
| W4 Zedboard Linux, first 3 s | 0.850 ± 0.018 | 1.014 ± 0.017 (1.19×) | 1.087 ± 0.018 (**1.28×**) |
| W4 Zedboard Linux, seconds 4 to 8 | 3.370 ± 0.038 | 4.198 ± 0.042 (1.25×) | 4.548 ± 0.052 (**1.35×**) |
| W4 nRF52840 Zephyr shell | 8.030 ± 0.169 | 14.90 ± 0.77 (1.86×) | 18.68 ± 0.32 (**2.33×**) |
| W1b nRF52840 + STM32H753 hub, serial, 20 µs | 0.365 ± 0.006 | 0.582 ± 0.010 (1.59×) | 0.725 ± 0.008 (**1.99×**) |
| W1a BLE pair, serial, 20 µs | 2.768 ± 0.392 | 4.455 ± 1.529 (1.61×) | 20.05 ± 0.21 (**7.24×**) |
| W1a BLE pair, serial, 10 µs (live link) | 1.416 ± 0.212 | 2.315 ± 0.671 (1.63×) | 11.02 ± 0.11 (**7.78×**) |
| W1a BLE pair, parallel, default quantum | 30.39 ± 3.15 | 39.60 ± 0.62 (1.30×) | 39.41 ± 1.05 (1.30×; not affected by the default) |
| W4 HiFive Unleashed Linux (5 harts in parallel) | 0.601 ± 0.042 | 0.801 ± 0.114 (1.33×) | 0.866 ± 0.022 (**1.44×**; within noise of the previous column) |
| W3 Cortex-A53 SMP Linux boot (4 cores in parallel) | 0.572 ± 0.013 | 0.643 ± 0.014 (1.12×) | 0.633 ± 0.012 (**1.11×**) |

What differs from the M1:

- **Everything is faster with the full stack, by 1.11× to 7.8×, but the factors are smaller than on the M1**
  (there: 1.9× to 10.7×). The Linux boots show it most: Zedboard 1.28× here against 2.84×, Cortex-A53 1.11×
  against 1.91×, HiFive 1.44× against 2.43×.
- **The reason is the baseline.** Pristine `master` is about twice as fast here as on the M1 for the Linux boots
  (Zedboard 0.850 against 0.437), because the i386 backend always had what topics 8 and 12 add to the aarch64
  backend (inline TLB lookup, short immediates, direct calls). Those two topics do nothing on this host.
- **With the full stack the two hosts end up close** for the Linux boots and the hub (Zedboard, first 3 s: 1.087
  here, 1.244 on the M1; seconds 4–8: 4.55 and 4.56; hub 0.725 and 0.729). The Ryzen is clearly ahead only for
  the Cortex-M and BLE workloads.
- **`master` in the default mode is noisy here** (BLE pair 2.01 to 3.04, W2 mode 1 4.06 to 6.24 within six runs):
  the hand-offs between the CPU thread and the time source thread depend on where the scheduler puts the two
  threads. With topic 2 as the default the spread is below 2 %.

**Each topic alone on `master`** (`perf-results/h3-master-topics-tlib.jsonl`, `h3-master-topics-infra.jsonl`).
One build per topic branch, all interleaved with pristine `master`. A cell is bold when the difference of the
means exceeds the larger standard deviation (the rule of "Method").

| Workload | `master` | 3 MPU | 4 PMU header | 6 dirty walk | 9 RISC-V SUM | 10 save_globals | 11 block prep. | 13 inline flags | 14 DACR |
|---|---|---|---|---|---|---|---|---|---|
| W2 MPU, Zephyr-style | 4.979 ± 0.059 | **6.213 ± 0.230 (+25 %)** | 5.054 ± 0.076 | 5.163 ± 0.275 | 5.066 ± 0.164 | 5.069 ± 0.194 | **5.185 ± 0.045 (+4 %)** | **5.383 ± 0.173 (+8 %)** | 5.251 ± 0.205 |
| W3 Cortex-A9, PMU off | 3.811 ± 0.212 | 4.034 ± 0.152 | **4.188 ± 0.327 (+10 %)** | 3.874 ± 0.168 | 3.966 ± 0.262 | 3.728 ± 0.221 | 3.701 ± 0.164 | **4.357 ± 0.137 (+14 %)** | 3.926 ± 0.073 |
| W4 Zedboard Linux, first 3 s | 0.863 ± 0.024 | 0.856 ± 0.018 | 0.836 ± 0.021 | 0.852 ± 0.021 | 0.838 ± 0.032 | 0.827 ± 0.008 | 0.841 ± 0.027 | 0.851 ± 0.030 | 0.864 ± 0.023 |
| W4 Zedboard Linux, seconds 4 to 8 | 3.327 ± 0.038 | 3.336 ± 0.035 | 3.284 ± 0.054 | 3.347 ± 0.019 | 3.313 ± 0.036 | **3.391 ± 0.032 (+2 %)** | 3.368 ± 0.044 | 3.360 ± 0.042 | **3.828 ± 0.036 (+15 %)** |
| W4 HiFive Unleashed Linux | 0.591 ± 0.041 | 0.605 ± 0.047 | 0.632 ± 0.024 | 0.624 ± 0.033 | **0.708 ± 0.089 (+20 %)** | 0.635 ± 0.042 | 0.627 ± 0.030 | 0.602 ± 0.057 | 0.625 ± 0.053 |
| W3 Cortex-A53 SMP Linux boot | 0.581 ± 0.021 | 0.573 ± 0.006 | 0.574 ± 0.013 | 0.577 ± 0.025 | 0.564 ± 0.005 | **0.603 ± 0.009 (+4 %)** | 0.590 ± 0.023 | 0.579 ± 0.024 | 0.584 ± 0.023 |
| W1b hub, serial, 20 µs | 0.362 ± 0.003 | 0.359 ± 0.006 | 0.358 ± 0.006 | 0.364 ± 0.010 | 0.360 ± 0.003 | 0.355 ± 0.018 | 0.360 ± 0.014 | 0.357 ± 0.009 | 0.353 ± 0.012 |

| Workload | `master` | 1 sync round | 2 (with 1; opt-in on) | 7 bus accesses | 5 (with 1, 2; both opt-ins, idle quantum 1 ms) |
|---|---|---|---|---|---|
| W1a BLE pair, serial, 20 µs | 2.816 ± 0.108 | **4.560 ± 0.574 (1.62×)** | **18.44 ± 0.64 (6.55×)** | 2.715 ± 0.383 | **64.44 ± 6.76 (22.9×)** |
| W1a BLE pair, serial, 10 µs (live link) | 1.417 ± 0.071 | **2.100 ± 0.645 (1.48×)** | **10.51 ± 0.49 (7.42×)** | 1.422 ± 0.072 | **55.63 ± 2.08 (39.3×)** |
| W1b hub, serial, 20 µs | 0.351 ± 0.007 | **0.359 ± 0.002 (+2 %)** | **0.431 ± 0.005 (+23 %)** | **0.509 ± 0.009 (+45 %)** | 0.430 ± 0.005 (as topic 2) |
| W4 nRF52840 Zephyr shell | 7.354 ± 0.434 | **13.77 ± 2.33 (1.87×)** | **18.17 ± 0.24 (2.47×)** | 7.551 ± 0.387 | **33.69 ± 0.45 (4.58×)** |
| W2 MPU, Zephyr-style | 4.690 ± 0.245 | **5.575 ± 0.053 (+19 %)** | **6.426 ± 0.102 (+37 %)** | **5.109 ± 0.206 (+9 %)** | 6.412 ± 0.030 (as topic 2) |
| W3 Cortex-A9, PMU off | 3.861 ± 0.238 | **4.178 ± 0.176 (+8 %)** | **4.362 ± 0.275 (+13 %)** | 3.711 ± 0.267 | 4.480 ± 0.278 (as topic 2) |

What this says about the single topics on x86-64:

- **Count clearly:** 2 (and 1 under it), 5, 7 (hub +45 %), 3 (MPU workload +25 %), 13 (Cortex-A9 +14 %, MPU
  workload +8 %), 14 (Zedboard once user space runs +15 %; nothing in the first 3 s, where it gave +8 % on the
  M1), 9 (HiFive +20 %, with one slow run of six in the sample).
- **Not clear from this table:** 4 (Cortex-A9 with the PMU off +10 %), 10 (Cortex-A53 boot +4 %, Zedboard
  seconds 4–8 +2 %), 11 (MPU workload +4 %; **nothing for Cortex-A9, where it gave +17–19 % on the M1**). They
  pass the rule, but so do effects that cannot be real, see the last point.
- **Nothing measurable:** 6, as predicted (on x86-64 only slow-path stores reach `helper_mark_tbs_as_dirty`).
- **Not applicable:** 8 and 12 (they change `tcg/aarch64` only).
- **The noise of `master` is larger than the rule assumes.** Two cells show it: topic 3 (MPU registers) is
  +6 % on the Cortex-A9 workload, which has no MPU, and in the first-3-seconds Zedboard row every topic is 0–4 %
  below `master`, including topic 9, which changes RISC-V code only. The CPU-bound rows have a standard deviation
  of 5–6 % on `master` because of the thread hand-offs, and six runs do not pin the mean down better than that.
  Effects below about 10 % need the comparison on top of the full stack, where the spread is 1–2 %.

**Correctness on H3:**

- **Bit-identical:** pristine `master` against the full stack, all 14 configurations, with the default
  translation cache and with 128 MiB from the start: 28 of 28 identical.
- **Unit tests** on the full stack: 635 tests, 629 pass, 6 skipped.
- **Robot** on the full stack, the same selection as on H1 (120 suites, 1 199 tests): 1 196 pass, 1 skipped, 2
  fail. `Zedboard.Should Ping Over TAP` needs root rights (see "Hosts"); `signal_handling.Should Quit On Sigint`
  fails on pristine `master` on this host in the same way (twice of twice on each build).
- **Robot, RISC-V and multi-core suites** (84 tests): 83 pass; the one failure is another TAP test
  (`zynqmp.Should Ping Over TAP Using An Ethernet Adapter Behind The SMMUv3`).
- The build has no warnings from GCC 16.2; a full build takes about a minute.

### x86-64 under Rosetta (2026-12-01, superseded by the section above)

Before H3 existed there was an x86-64 Linux machine under Rosetta on the same M1 (OrbStack,
Ubuntu 24.04, .NET 10.0.404), which runs the i386 TCG backend of tlib; `master` (71b928b3) and the full stack
(tlib `cbc8e944`, infrastructure `e21fa3e40`, i.e. with topic 2 as the default) were built there.

- **Bit-identical:** all 14 configurations give the same UART output, executed instructions and PC per CPU and RAM
  hash for pristine `master` and the full stack (translation cache of 128 MiB).
- **Robot** on the full stack: the four new tests (`arm-arithmetic-flags`, `arm-domain-access-control`, `riscv-sum`,
  `time-source-thread-execution`), `mpu`, `pmp`, `tb_overwrite`, `memory-invalidation`, `arm-thumb`, `arm-ge-flag`,
  `arm-performance-monitoring-unit` and the platform suites `Zedboard`, `SiFive-FU540`, `NRF52840` and
  `STM32F4_Discovery`: 124 tests, 122 pass, 1 skipped, 1 failed (`Zedboard.Should Ping Over TAP`: no TAP device in
  the machine).
- **Timings, indicative only** (n=3, `perf-results/x64-rosetta-quick.jsonl`; no option set; everything, including
  the code tlib generates, is x86-64 code translated by Rosetta, which makes code generation far more expensive
  than on real hardware):

  | Workload | `master` | all (topic 2 as the default) |
  |---|---|---|
  | W2 MPU, Zephyr-style | 1.28 ± 0.31 | 6.30 ± 0.08 |
  | W3 Cortex-A9, PMU off | 1.34 ± 0.07 | 3.64 ± 0.04 |
  | W1b hub, serial, 20 µs | 0.132 ± 0.002 | 0.474 ± 0.009 |
  | Zedboard Linux, first 3 s | 0.151 ± 0.000 | 0.171 ± 0.001 |
  | Zedboard Linux, seconds 4 to 8 | 0.385 ± 0.001 | 0.493 ± 0.005 |
  | HiFive Unleashed Linux, first 3 s | 0.118 ± 0.021 | 0.172 ± 0.002 |

  Topics 8 and 12 are not in play here (aarch64 backend), so what these rows show is the host-independent part:
  topics 1–7, 9–11, 13, 14 and the default of topic 2.

### Testing of proposals 11–13

(Proposal 14 was verified the same way afterwards, on tlib `topic/integration` `cbc8e944`; see its text.)

All on the build with proposals 1–13 applied (tlib `topic/integration` `292abc36`), H1:

- **Guest-visible results bit-identical** to the build with proposals 1–10 (UART output, executed instructions and
  PC of every CPU, SHA-256 of RAM at a fixed virtual time, fixed seed) for the 14 configurations listed in
  proposal 8, with the default translation cache and with a cache of 128 MiB from the start (see "Open hot spots"
  for why both).
- **Emitter tests** (`tools/perf/aarch64_backend_test`): 76 200 cases, 229 500 TLB lookup checks, 0 failed.
- **Robot**, 117 files, 1192 tests: 1190 pass (two of them only when their suite is run again alone, after the
  harness race at parallel start-up), 1 skipped, 1 failed (`Zedboard.Should Ping Over Vmnet Helper`, which needs a
  host helper and fails on pristine `master`). Includes the new `arm-arithmetic-flags.robot` (3 cases, 360 checks).
- **Robot, further suites**: RISC-V ISA and architecture tests, five RISC-V Linux/Zephyr platforms, `zynqmp`,
  `zynqmp_linux`, `ARM_Cortex-R8`, `arm-signals-unit`: 82 of 82 pass.
- Every commit builds on its own without warnings; tlib also compiles for an x86-64 host (i386 backend) with them.

## Tried and rejected

| Experiment | Result | Why rejected |
|---|---|---|
| Inline TCG fast path for `helper_prepare_block_for_execution` (tlib branch `perf/inline-block-header`) | W3 PMU off 1.86 ± 0.02 vs 2.30 ± 0.10 with the helper (−19 %); W2 gain reduced from +11–16 % to +1–3 % | ~20 extra TCG ops per block cost more host code than one helper call |
| `MonitorCondition` no-waiter fast path alone | 2.92 ± 0.07 vs 2.95 ± 0.17 (1.17.0, short warm-up) | within noise alone; kept as part of the series, which is measurable as a whole |
| `DOTNET_TieredPGO=0` | −7 % at steady state (7.86 ± 0.08 vs 8.44 ± 0.06), +59 % in the first seconds | only helps short runs; default is best for long runs |
| `DOTNET_TieredCompilation=0` | −15 % at steady state (7.21 ± 0.01), +67 % in the first seconds | same |
| `DOTNET_ReadyToRun=0` | −1 % at steady state, +71 % in the first seconds | no steady-state gain |
| Server GC, 64 MB gen-0 budget | +3 % / +4 %, sd 3–4 % | within noise |
| Host pinning in the VM (`taskset`) | 1 vCPU 1.74 ± 0.11, 2 vCPUs 1.49 ± 0.20, 4 vCPUs 2.72 ± 0.44 | changes the cost model, does not help |
| Zephyr `userspace`/`mem_protect` ztests as W2 | done in < 0.25 s virtual | too short to measure; kept as correctness tests |
| Cortex-A53 Linux boot as PMU workload | PMU helper absent from the profile | tlib has PMU counting for 32-bit ARM only |
| aarch64 backend: `dmb` after guest stores only when several cores are registered | W2 3.005 → 3.013, PMU 2.655 → 2.658, Zedboard 0.823 → 0.827, HiFive 0.525 → 0.538 ± 0.03 (n=3) | within noise on an M1 |
| aarch64 backend: callee-saved registers R19–R26 for the allocator, picked first | W2 3.036 ± 0.009 → 3.011 ± 0.008 (−0.8 %); Cortex-A53 boot 0.484 ± 0.020 → 0.464 ± 0.018; Zedboard 0.808 ± 0.026 → 0.835 ± 0.026; HiFive 0.514 ± 0.039 → 0.533 ± 0.025 (n=6) | no consistent gain: slightly slower where the noise is low, within noise elsewhere. Globals are evicted at every call and guest memory access anyway (`save_globals`), so only short-lived temporaries could profit |
| Not maintaining the hash table of stores around stores of guests that never read it (32-bit Arm, ...) | not built | mixed machines (e.g. Cortex-A53 + Cortex-R5 on one bus) need the stores of every core recorded |
| Skipping the global memory lock in the store helper when no reservation exists (old atomics) | not built | would widen the existing window between cancelling reservations and the store itself in parallel execution |
| Common case of block preparation as inline TCG operations (three versions, 41 → 30 host instructions per block header; tlib branch `dev/hotspots`, local) | at steady state the best of all: W2 3.038 → 3.310 ± 0.026, Cortex-A9 with PMU 2.597 → 3.194 ± 0.043; **boots slower**: Zedboard 0.823 → 0.817, Cortex-A53 0.508 → 0.447 ± 0.011 (n=3) | ~30 more TCG operations and three more basic blocks for every translated block. The lean helper (topic 11) gets three quarters of the gain and makes boots faster |
| aarch64 backend: save only R27, R28 and LR in the prologue | not measured | wrong: operand constraints (`"r"`) are not masked with the allocatable registers, so generated code can use R16, R17, R19, … |
| Inline test of `exception_index` after every instruction with a store, calling `helper_try_exit_cpu_loop` only when needed (tlib branch `dev/inline-exit-check`, local) | W2 3.779 ± 0.023 → 3.761 ± 0.032; Zedboard 0.978 → 0.984; HiFive 0.745 ± 0.075 → 0.703 ± 0.051; Cortex-A53 0.554 → 0.532 (n=6) | within noise everywhere, although the helper is 0.9–1.6 % of the samples of the Linux boots |
| aarch64 backend: `not`, `neg`, `andc`, `orc`, `eqv`, `ext*`, `rotl`/`rotr` as single instructions (tlib branch `dev/aarch64-optional-ops`, local) | W2 3.316 → 3.313; Cortex-A9 3.219 → 3.228 (medians); serial Linux boots, n=8: HiFive 0.608 ± 0.026 → 0.593 ± 0.015, Cortex-A53 0.503 ± 0.014 → 0.510 ± 0.016 | within noise: the expansions they replace are 2–3 cheap instructions and not frequent enough |
| Looking up the next block from generated code instead of returning to the main loop for indirect and cross-page jumps (a helper with the checks of the inner loop of `cpu_exec` and the jump cache lookup, then the existing `jmp` operation; tlib branch `dev/goto-ptr3`, local) | before topic 14 (n=3): Cortex-A9 compute 3.370 → 3.577 (+6 %), others within noise. On top of topic 14 (n=3): Cortex-A9 3.368 ± 0.023 → 3.460 ± 0.172, with PMU 3.268 → 3.396 ± 0.130; W2 3.730 → 3.725; Zedboard 1.061 → 1.041 and 3.575 → 3.533; **Cortex-A53 boot 0.570 ± 0.018 → 0.527 ± 0.017**; HiFive 0.831 → 0.769 ± 0.051; hub inline 0.725 → 0.734 | a few percent for one compute workload, slower boots (six more TCG operations and a label at every such exit), nothing elsewhere. The round trips that mattered on Zedboard were jump cache misses after TLB flushes, which topic 14 removes at the source |
| RISC-V: flush only one page for `sfence.vma` with an address | not built | after topic 9 the HiFive boot has ~7 000 flushes per hart in its first 3 s and fewer later; not a measurable share |
| `icount` of a translated block moved next to `dirty_flag` (into padding of `TranslationBlock`), so that the block header and the block lookup read one cache line of the block's descriptor instead of two (tlib branch `dev/tb-layout`, local) | n=6: MPU workload 6.241 ± 0.039 → 6.212 ± 0.020; Cortex-A9 5.424 ± 0.012 → 5.422 ± 0.070, with PMU 5.01 ± 0.34 → 5.269 ± 0.014 (one slow run in the base); Zedboard 1.225 ± 0.046 → 1.228 ± 0.042; HiFive 0.725 ± 0.052 → 0.713 ± 0.017; Cortex-A53 0.568 ± 0.033 → 0.545 ± 0.029 (`perf-results/h1-master-tb-layout.jsonl`) | within noise everywhere on the M1 (128-byte cache lines, and the descriptors of hot blocks stay in the cache) |
| Block header generated inline by the backend: a `block_header` TCG operation emitted by the aarch64 backend as about 20 instructions, the helper called only in the unusual cases (tlib branches `dev/header-op` on top of topic 20 and `dev/header-op-only` without it, local; bit-identical on 14 of 14) | n=5–6, against the build with topics 1–19. Operation alone: Cortex-A9 5.485 ± 0.013 → 5.711 ± 0.031 (+4 %), MPU workload 6.262 → 6.288 (noise), Zedboard boot 1.295 ± 0.015 → 1.207 ± 0.025 (−7 %), HiFive 0.742 → 0.696, Cortex-A53 0.572 ± 0.027 → 0.514 ± 0.022 (−10 %). On top of topic 20, with the slow path in the footer as TCG operations: Cortex-A9 +7 % in total (5.889), Zedboard −5 %, HiFive −8 %, A53 −9 %. With a slow path of four instructions emitted by the backend: Cortex-A9 5.676 → 5.855 (+3 % over topic 20), MPU workload 6.437 → 6.360 (−1 %), Zedboard 1.291 ± 0.006 → 1.228 ± 0.025 (−5 %), HiFive and A53 within noise. With a translation cache of 128 MiB from the start all boots are within noise | faster at steady state for one workload, slower while booting: each block is 60–100 bytes larger, so the cache fills, is flushed and regrown sooner. Third time an inline header loses this way (topic 11 twice); a gain would need the cache growth to be cheaper first |
| `ExceptionKeeper.ThrowExceptions` without the `ThreadLocal` read and LINQ `Any()` in the usual case (a counter of pending exceptions), on top of topic 18 | BLE pair 20 µs 9.69 ± 0.07 → 9.64 ± 0.11, 10 µs 5.16 ± 0.02 → 5.18 ± 0.04 (n=6) | within noise |
| Guest registers kept in host registers across guest memory accesses (write them back before the access, but do not evict them; callee-saved registers first in the aarch64 allocation order; tlib branch `dev/sync-globals`, local). Built as an upper bound without the reload after a slow-path call that a correct version needs | W2 6.236 ± 0.021 → 6.305 ± 0.050 (+1.1 %); Cortex-A9 5.17 ± 0.49 → 5.44 ± 0.04 and 5.27 ± 0.03 → 5.01 ± 0.34; Zedboard 1.288 → 1.301 ± 0.040; HiFive, Cortex-A53 +1–2 % within noise (n=3) | at most 1 %, and the correct version would be slower than this bound. The reloads it saves are cheap (L1 hits); the generated code is not where the time goes |
| `MonitorCondition.Waiter`: spin for a bounded time (50 / 200 µs) before blocking (infrastructure branch `dev/spin`, local) | default mode: W2 3.757 → 5.616, Cortex-A9 3.368 → 5.039, BLE pair in parallel 12.8 → 25.3 / 30.4; hub −8 % / +8 %; Cortex-A53 SMP 0 / −5 %; HiFive within noise (n=3) | keeps a second core busy, and upstream switched to blocking on purpose (8a9ad433d). For one CPU, topic 2 gains more (6.200 / 5.410) without spinning. Kept as evidence for the regression report (decision 3) |

## Open hot spots and ideas (not done)

- **Guests that only compute: the block header, what is left after topic 20** (profiles on H2, 2026-12-02,
  build with topics 1–18: the helper was 15 % of all samples for the MPU workload and 24–25 % for the Cortex-A9
  compute workload, the generated code 23–31 %, `cpu_exec` another 13–16 %). Topic 20 took the counting from
  14 to about 8 instructions; the helper is now 23 instructions with 6 loads and 3 stores. Generating it inline
  is rejected (three attempts, see "Tried and rejected"). What is left in it are four tests per block
  (`exception_index`, `exit_request`, `tb_restart_request`, `dirty_flag`) and the store of `current_tb`;
  merging the three request fields into one word would save two loads and two branches but changes who writes
  them (other threads set `exit_request`). Not started.
- **Growing the translation cache is what makes larger code slow while booting**: three experiments that made
  blocks larger lost 5–10 % on the Linux boots and nothing with a cache of 128 MiB from the start. The cache
  starts small and every time it is full all blocks are thrown away and translated again. A larger start size
  or growing without a flush would help boots and would make inline code affordable. Not looked into.
- **Synchronisation with small quanta, what is left** (profile of the BLE pair on H2, serial on the time source
  thread, 20 µs): locks are 29 % of all samples inclusive, over about 20 call sites of 0.4–3 % each
  (`ExecuteGrantedInterval`, `TimeHandle.WaitUntilDone`, `InnerExecute`, `TryGrantTimeIntervalAndExecuteInline`,
  `UnlatchAll`, `SealableValue.Seal`, …; `MonitorSmartLock` asks `Monitor.IsEntered` before every enter, 2.3 %).
  No single site is worth a change on its own.
- **Peripheral accesses, what is left after topics 7, 16 and 17** (profile of the hub workload on H2, 2026-12-02):
  on Linux arm64 `_dl_tlsdesc_dynamic` is 10 % of all samples (topic 19 reduces it to 2.4 % in `_dl_tlsdesc_return`) (every thread-static access and every `Monitor`
  enter/exit of the runtime goes through it; the bus keeps its access context in a `ThreadLocal`, takes the lock
  of the peripheral and the lock of the per-context collection for every access); `SystemBus.ReadDoubleWord` 5 %
  self, the lookup of the peripheral 4 % (a lock and two dictionary lookups, one of them keyed by the CPU
  object), the tag lookup 1.6 %, `ReadInner`/`WriteInner` 10 % (mostly the callbacks of the peripheral, inlined).
  Each of these is one or two percent; a cache of the last peripheral per CPU would remove several at once but
  needs invalidation on every change of the bus.
- **TLB conflicts cost a slow-path call even with the victim TLB** (topic 17). Removing them needs a different
  index function (mixing in higher address bits) or a larger TLB, both in the generated code of every access.
- **.NET JIT during the first seconds:** `libclrjit` is 15–19 % of the samples of the Linux boots measured from
  reset. `DOTNET_TieredPGO=0` made the first seconds much faster and the steady state 7 % slower when I tried it
  on v1.17.0 (see "Tried and rejected"); it may be worth a documented setting for test suites, which are all
  short runs. Not a code change.

- **tlib imports go through three delegate invocations and a marshalling stub** (`NativeBinder`: wrapper →
  `Delegate.CreateDelegate` over the marshalled delegate's `Invoke` → IL stub, which also saves `errno`). ~8–10 %
  of the inline critical path for W1a (`SinglecastDelegateInvokeStub`, `StubHelpers::SetLastError`,
  `JIT_InitPInvokeFrame`). The wrappers are already emitted IL; emitting an unmanaged `calli` there would remove
  two delegate hops and the stub. Estimated +4 % on sync-bound workloads; touches every CPU on every host OS.
- **`TlibGetExecutedInstructions` is a second P/Invoke after every `TlibExecute`** (~5 % of the inline path).
- **Locks on the inline path**: ~27 % of the master thread, spread over ~20 call sites at 1–3 % each
  (`TimeHandle` latch/grant/report/wait, `ReportTimeProgress`, `SynchronizeVirtualTime`, clock source,
  `SealableValue`). A combined grant + wait for inline sinks would remove several, at the cost of a second code path
  through the handle protocol.
- **Block preparation, what is left after topic 11**: the helper is still called for every block (27 instructions
  on aarch64 plus the call) and still 15 % of all samples for a guest with blocks of 1–3 instructions. Per block it
  loads and stores `instructions_count_value`, `_declaration` and `_total_value`, and tests `exception_index`,
  `exit_request`, `dirty_flag` and the instructions left. A single decrementing budget as in QEMU (one load,
  subtract, branch) would be cheaper, but changes tlib's instruction counting throughout (PMU, RISC-V cycle CSRs,
  the profiler and `cpu_restore_state` read these fields).
- **Returning to the main loop** (`cpu_exec`: 6.8 % of all samples for Zedboard Linux before topic 14, 7.0 % for
  the Cortex-A9 workload): every indirect jump, every direct jump to another page and every block that ends with a
  state change goes through the epilogue, ~15 checks, `tb_find_fast` and the prologue. For Zedboard most of the
  cost was the slow path of the lookup after TLB flushes (fixed by topic 14). A lookup helper called from the
  generated code was tried and rejected (see above); what remains is the jump cache itself: 10–25 % of the lookups
  miss in the Linux boots (4096 entries, cleared by every TLB flush).
- **Local temporaries are written to the TCG frame at the end of every basic block, also when the frontend has
  freed them** (the liveness analysis treats local temporaries as live at block ends). The 32-bit Arm frontend
  creates a local temporary for every register it reads (`load_reg`). Emitting a `discard` when a local temporary
  is freed would remove these stores; it would also turn any use-after-free in a frontend from "works by accident"
  into a wrong value, so it needs an audit. Not tried.
- **The executed-instructions count depends on when the translation cache is flushed** (see the log, day 3,
  15:25): Zedboard Linux executes 298 832 228 instructions in 3 s with the default cache and 298 832 319 with an
  8 MiB cache, on pristine `master`. Blocks cut at quantum ends disappear with the flush, and something that
  depends on the block structure follows (not found; PC, UART output and RAM are the same at the end). It means
  results can differ between hosts and between versions that generate code of a different size.
- **Linux boots after topics 8–10** (profile on H2): the generated code itself is ~18 % of all samples, the .NET JIT
  10–18 % (the measured window starts at reset, so Renode's own start-up is in it), hand-offs between the CPU
  threads and the time source 5–9 % (`ThreadNative_SpinWait`, `wake_up_q`; every quantum in the default execution
  mode), `cpu_exec` 2–6 %, `helper_prepare_block_for_execution` 3 %, translation
  (`tcg_reg_alloc_op`, `tcg_gen_code`, `tcg_optimize`, `tcg_liveness_analysis`, cache flushing) ~8 %.
- **aarch64 backend, what is still "mvp"** after topics 8 and 12: `deposit`, `movcond`, `bswap` and `div` are
  disabled (TCG expands them or calls a helper); `not`, `neg`, `andc`, `ext*` and `rot*` were implemented and made no
  measurable difference (rejected), so I would not expect the rest to either.
- **`save_globals` writes back and evicts every global at every guest memory access** (`TCG_OPF_CALL_CLOBBER`), on
  the fast path too, on all hosts. Guest registers are therefore reloaded after every load and store. Newer QEMU
  avoids this with out-of-line slow paths; a large change.
- **RISC-V:** `sfence.vma` (with or without an address or ASID) and `satp` writes still flush everything. After
  topic 9 that is ~7 000 flushes per hart in the first 3 s of the HiFive boot and fewer later: not a measurable
  share. MXR changes still flush (none in that boot).
- **Hand-offs between a CPU thread and the time source in the default mode**: about 40 % of the capacity of a
  machine with one CPU (W2 3.76 against 6.20 with topic 2, n=3). Not changed: topic 2 is the fix and is opt-in
  (decision 13); spinning instead of blocking is the other lever and not something I would propose (see "Tried and
  rejected").
- **Multi-core guests with the old atomics** (32-bit Arm, ...): every store takes a global mutex twice in the
  helper (`acquire_global_memory_lock`/`release_global_memory_lock` around `register_address_access`), and the
  hash table of stores is maintained around every store although such guests never read it (mixed machines need
  it). Not measured: no such workload.
- **`SocketServerProvider.WriterThreadBody` spins on a stopwatch** for a while after every write ("lowest possible
  latency"): `clock_gettime` called from it is 6–8 % of all samples in the profiles of the two compute workloads
  (W2, W3). A separate thread, so it only costs when cores are scarce; I did not look into which socket it serves.
- **Bus accesses, what is left after topic 7** (profile of W1b on H2): the register framework itself
  (`PeripheralRegister.ReadInner`/`WriteInner` 14 % self: three loops over all fields with a virtual call per field
  and callback; aggregating the read masks per register would shorten one of them), locks on the way
  (`ContextKeyDictionary` lookups under a lock, the peripheral's lock; on Linux arm64 every `Monitor` enter/exit
  and every thread-static access costs a `_dl_tlsdesc_dynamic` call, 8 % in total), the reverse P/Invoke
  transition, and `helper_mark_tbs_as_dirty` (3.6 %), which is still called for every slow-path store.
- **The never-true guard in `helper_mark_tbs_as_dirty`** (see proposal 6): with `||` the function would return at
  once for nearly all slow-path stores, but stop marking blocks on pages without a matching code TLB entry.
- **Stepping several CPUs with serial execution** is racy on pristine `master` (see log, day 2 00:30).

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
- **21:20** W3: the public Cortex-A53 Linux boot (`w3_cortex_a53_linux.resc`) reaches `buildroot login:` before 2 s
  virtual (6.4 s wall on H1). Profile (H2): code translation (~10 %: `tcg_gen_code`, `temp_save`, `tcg_optimize`) and
  page-table walks (~6 %: `get_phys_addr_v8`, `ldq_phys`); `helper_prepare_block_for_execution` 0.7 %, the PMU helper
  absent. tlib implements PMU counting only for 32-bit ARM (`arch/arm`); the AArch64 core has none. So the reported
  profile (PMU 13 %) must come from a 32-bit Cortex-A/R. Wrote a public synthetic W3 instead (Cortex-A9 bare-metal,
  branchy code, PMU off / counters on / counters + overflow interrupts). It reproduces the pattern on the CPU thread:
  `prepare_block_for_execution` 9–12 %, PMU helper 6 % (modes 0/1) and 10.8 % (mode 2).
- **21:30** Found that the PMU helper is called in mode 0 although the guest never enables the PMU: the block header
  loads 32 bits from the `bool counters_enabled`, which includes the following `uint16_t counters_number` (non-zero
  on every core with PMU counters). Fix (`perf/arm-pmu-block-header`): byte load, skip the call also without overflow
  interrupts (the helper returns at once then), and no float conversion / divisions in the helper in the common case.
  Mode 0 +17.6 % (2.23 ± 0.11 vs 1.90 ± 0.17), mode 1 +14.6 %, mode 2 +6.6 % (n=6, 0.5 s warm-up). Bit-identical;
  `arm-performance-monitoring-unit.robot` 17/17 OK.
- **21:45** Tried: generating the common case of `helper_prepare_block_for_execution` inline in TCG (setcond chain,
  one branch to the helper). **Rejected:** 15–20 % slower on W3 (mode 0 1.86 ± 0.02 vs 2.30 ± 0.10) and it cancels most
  of the W2 gain; ~20 extra TCG ops per block cost more host code than the one helper call. Kept on branch
  `perf/inline-block-header` for reference.
- **22:00** Two more small C# commits (`TryPulse*` validate the gate only in debug builds — the parked CPU thread
  counts as a waiter in inline mode; `AdvanceImmediately` checked before `ElapsedVirtualHostTimeDifference`).
  Within noise individually (inline W1a 4.20 ± 0.27 vs 3.99 ± 0.18). Lock costs on the inline path are spread over
  ~20 call sites at 1–3 % each; no single target left.
- **22:10** **Measurement method problem found.** Capacity of each consecutive 2 s virtual segment of W1a from reset:
  base 1.47 2.05 2.27 3.73 3.74 …, inline 2.14 3.41 3.39 3.17 5.41 8.14 8.19 … — steady state is reached only after
  6–10 s virtual; before, JIT tiering (tier-0, instrumented, OSR code) dominates. All W1 numbers before this point
  (0.5 s warm-up) under-report the steady state for every build. Runtime knobs on W1a inline (n=4):
  | | 0.5 s warm-up | 20 s warm-up |
  |---|---|---|
  | default | 4.28 ± 0.39 | **8.44 ± 0.06** |
  | `DOTNET_TieredPGO=0` | 6.79 ± 0.25 | 7.86 ± 0.08 (−7 %) |
  | `DOTNET_TieredCompilation=0` | 7.15 ± 0.05 | 7.21 ± 0.01 (−15 %) |
  | `DOTNET_ReadyToRun=0` | 7.33 ± 0.29 | 8.35 ± 0.02 (−1 %) |
  Defaults are best for long runs; disabling tiered PGO/compilation only helps the first seconds (short CI tests).
  Same effect in thread mode (n=4, 0.5 s warm-up: default 3.22, TieredPGO=0 4.18, TieredCompilation=0 4.26,
  ReadyToRun=0 4.24). Server GC and a 64 MB gen-0 budget: within noise. Decision: suite warm-up 12 s virtual for W1,
  6 s for W2/W3 (CPU-bound); boot-type workloads (W3 Linux, W4) are measured from reset on purpose.
- **22:40** Steady-state suite on H1, see "Results". W1a 20 µs: **2.17×** with inline execution.
- **23:00** W3 Linux boot and W4 (from reset, n=4): Cortex-A53 Linux boot 1.00× (translation-bound), HiFive Unleashed
  +2 % (noise), nRF52840 shell +32 %, Zedboard Linux +7 % (within noise). Bit-identical for Zedboard (11 KB console),
  HiFive Unleashed (10 KB) and nRF52840 shell, with and without inline execution (serial, fixed seed). Parallel
  execution of the 4-core A53 is not reproducible run to run even for v1.17.0; with serial execution base and new
  are bit-identical (all 4 instruction counts).
- **23:15** Rebase onto upstream `master` (renode 71b928b3, infrastructure 55ef62e4e, tlib c9eea673):
  - Upstream changed the same code: `InnerExecute` restructured (still a `PhaseExecutor` + lambdas per round),
    `LatchAllAndCollectGarbage` now uses a `Nodes()` iterator (allocates per round again), `UpdateHandle` already has
    the single readiness check (my commit dropped), `MonitorCondition` waiters block via `Monitor.Wait` after a short
    spin (hand-offs become kernel wake-ups more often), PRIVDEFENA handling moved into tlib (`c1_sys`; the
    "no flush on disable" reasoning still holds: with the MPU disabled every access is RWX).
  - Topic branches re-applied (not mechanically rebased) and pushed: infrastructure
    `topic/time-sync-round-overhead` (9 commits), `topic/serial-execution-on-time-source-thread` (6 commits incl.
    tests); tlib `topic/arm-mpu-tlb-flush` (2), `topic/arm-pmu-block-header` (2).
  - `master` requires .NET 10 (`net10.0`, `Renode.slnx`); installed SDK 10.0.404. (The installer overwrote the signed
    `dotnet` host in place; macOS then killed it on launch until the file was replaced by a copy.)
  - UnitTests.csproj on `master` + all topics: 625 passed, 6 skipped, 0 failed (incl. 4 new inline tests).
- **Day 2, 00:30** Robot validation on `master` with the execution mode *forced on by default* (test builds only:
  `ExecuteInSerial = true`, and for the new code also `ExecuteSinksOnTimeSourceThread = true`, set in the
  `MasterTimeSource` constructor), all 109 suites of `tests/unit-tests` with test cases plus NRF52840,
  STM32F4_Discovery, Zedboard, ARMv8M, ARMv8M-TrustZone, ARMv8A-Linux, ARMv8R, ARMv8R-PMSA (`-j 6`):
  - pristine `master`, serial forced: 1123 OK, 3 failed (`NRF52840 … Shell On UARTE`, `Zedboard … Vmnet Helper`
    (needs a host helper), `riscv-amocas` — the latter **hangs**, 1900 s until killed).
  - all topics, serial + inline forced (without `riscv-amocas`): 1121 OK; of 1125 tests in both runs, two differ:
    `hst-delayed-cpu-registration` and one `armv8-load-store-exclusive` test hung. Both single-step two CPUs of one
    machine. Investigated: `hst-delayed-cpu-registration` **also hangs on pristine `master` with serial execution
    forced, in 13 of 15 standalone runs** (the pass in the big run was the lucky case); the
    `armv8-load-store-exclusive` test passes 3/3 standalone on both builds. Conclusion: stepping several CPUs under
    forced serial execution is racy upstream; not caused by these changes. (Forcing serial execution onto tests
    written for the default mode is a stress method, not a supported configuration.)
  - Lesson for the bisection: a first bisection over the commits gave inconsistent results (commit 1 hangs,
    commits 1–2 pass, commits 1–5 hang) until repeated runs showed the race.
- **01:00** Mistake found by building the branches separately: `topic/serial-execution-on-time-source-thread` did not
  compile on its own (it uses `MonitorCondition.HasWaiters` from the sync-round topic); only the merge had been
  built. The topics are now **stacked** (sync-round → inline → idle quantum) and the proposal says so.
- **01:10** Inline execution now also applies to a time source with a single sink in parallel execution (one
  machine with one CPU: serial ≡ parallel).
- **01:30** New opt-in feature, **idle quantum** (`emulation SetGlobalIdleQuantum "<seconds>"`, needs inline
  execution): W1a executes guest instructions for < 3 % of the virtual time (13 M instructions in 5 s on a 100 MIPS
  core), so most 20 µs rounds are empty for every machine but cost as much as busy ones. At a sync point, when
  every sink is idle (new `tlib_is_idle` export = `cpu_exec` would return WFI at once; nothing queued for the CPU)
  and no clock-source limit of any machine or delayed action is due for K quanta, K quanta are granted at once
  (≤ `IdleQuantum`). The CPU loop already skips WFI time up to the nearest clock limit, and
  `BaseClockSource.Advance` is lazy below the limit (one advance of K·Q ≡ K advances of Q), so the results are the
  same; the quantum containing the wake-up is granted as usual. Guards: no idle interval while `SyncHook` /
  `SinksReportedHook` have subscribers (event player, access profiler, pending reset/pause), while a
  'set and revert after' command for externals is queued, with a profiler attached, in debug mode or with
  `neverWaitForInterrupt`. First check: W1a 5 s with `IdleQuantum` 1 ms is **bit-identical** to pristine `master`.
- **02:30** Measured everything on `master` (H1), see "Results". Finding on the method: with the idle quantum the
  first suite gave 14.9–33.1 for the BLE pair (sd 37 %). Cause: fast configurations pass the 12 s *virtual* warm-up
  in about a second of wall time, i.e. before .NET's tiered JIT has settled. The suite now also requires ≥ 8 s of
  *wall* warm-up (`--min-warmup-wall`); the same configuration then gives 50.7 ± 0.9.
- **03:00** Idle quantum, determinism against pristine `master` (fixed seed; UART, executed instructions and PC per
  CPU, SHA-256 of RAM): 14 configurations bit-identical with inline execution + `IdleQuantum` 1 ms; 60 s of the BLE
  pair and 60 s of the nRF52840 shell with 10 ms as well. UnitTests: 635, all pass (a flaw in one of my new tests —
  the longest interval was measured before the event provider was registered — fixed first).
- **03:30** Stepping suites (50 Robot suites that single-step or use GDB; 656 tests), run twice per build with the
  modes forced on as before: pristine `master` (serial forced) 27 and 32 failures; all topics (serial + inline
  forced) 1 and 10 failures, none of them failing only with the changes. One inline round did not exit within
  600 s although every test had finished (not reproduced, **unexplained**).
- **04:00** Per-commit build check on `master`: each of the 21 infrastructure commits (9 + 7 + 5, stacked) builds on
  its own. Pushed: infrastructure `topic/serial-execution-on-time-source-thread` (restacked), `topic/idle-quantum`;
  tlib `topic/is-idle-export`.
- **04:30** Linux arm64 VM (H2) on `master`, see "Results": BLE pair 0.29 → 13.7 (inline) → 57.7 (idle 1 ms).
  The unchanged code is 3× slower in the VM than on macOS (thread wake-ups), the inline numbers are higher than on
  macOS.
- **05:00** Robot test for both options (`tests/unit-tests/time-source-thread-execution.robot`, renode branch
  `topic/time-source-thread-tests`): BLE pair connects and delivers notifications with inline execution and with the
  idle quantum; executed instructions and PCs after 3 s equal those of execution on CPU threads; single machine in
  parallel execution. 4/4 pass.
  **Finding while writing it — W1a at 20 µs is not a live BLE link.** The peripheral never reports `Connected` at a
  20 µs quantum, on pristine `master` too, serial or parallel (the central does; then nothing more happens: no
  notifications). At 10 µs — the quantum of the upstream demo script, whose comment says the BLE stack requires
  it — both connect and notifications flow (5 in 6 s); at 100 µs the peripheral connects, disconnects and connects again, without notifications.
  So the 20 µs numbers describe a pair that scans/advertises with one side believing it is connected. They are
  still valid as measurements of what was asked (same guest-visible behaviour before and after), but the
  representative BLE number is the one at 10 µs, added as suite `w1-live`.
- **05:40** `w1-live` on H1 (n=6): 0.466 ± 0.003 (`master`) → 0.484 ± 0.001 (all topics, 1.04×) → 4.91 ± 0.04
  (inline, 10.5×) → 43.9 ± 0.9 (idle 1 ms, 94×) → 49.6 ± 0.6 (idle 10 ms). Determinism at 10 µs over 20 s (UART,
  instructions, PC, RAM hash; fixed seed): inline, idle 1 ms and idle 10 ms all identical to pristine `master`.
- **06:00** H2: the Zedboard "all topics" value of the VM suite (0.371 vs 0.410, −10 %) did not reproduce: n=8
  gives 0.400 ± 0.007 vs 0.412 ± 0.009. VM noise.
- **06:10** Profile of W1b (hub, inline, H2): the STM32H753 polls a UART, so the profile is the bus-access path.
  `cpu_get_phys_page_debug` **14.3 % self**, `_dl_tlsdesc_dynamic` 10.9 % (.NET thread statics on Linux arm64:
  `ThreadLocal` of the bus context and of the pause guard, locks), `libcoreclr` 10.7 % (reverse P/Invoke),
  guest code 8.3 %, `PeripheralRegister.ReadInner` 6.8 %, `SystemBus.ReadDoubleWord` 4.5 %.
- **06:20** Cause of the first one: every slow-path store ends in `helper_mark_tbs_as_dirty` (tlib), which translates
  the written address again with `cpu_get_phys_page_debug` whenever the code TLB has no entry for it — always for
  peripherals. The guard meant to prevent that (`pc < tb->pc && pc >= tb->pc + tb->size`) cannot be true since a
  2023 change (36175b36). Fix (topic 6): take the physical page from the write TLB entry the store has just used
  (same derivation as `get_page_addr_code`), translate only if there is none. I did **not** change the guard to
  `||`: that would stop marking blocks on pages without a matching code TLB entry (one-shot pages), a behaviour
  change that is upstream's call; it is described in the proposal.
  Check with a temporary build computing both values per call: 165 M calls over hub, W2 (both), Zedboard, HiFive,
  A53 — 0 mismatches, 0.2 M TLB misses (after MPU register writes; old path taken). Zedboard Linux makes 109 M of
  these translations in its first 4 virtual seconds.
- **06:50** Topic 6 measured (H1, n=6): see "Results". First change that speeds up the Linux boots.
  Determinism: all 14 configurations identical to pristine `master` (full stack + inline + idle 1 ms).
  (Slip while preparing the commit: a `git checkout` + `git stash drop` discarded the patch; re-applied from the
  script and re-verified by the build and the measurements above.)
- **07:30** Topic 7, cheaper peripheral accesses (infrastructure `topic/bus-access-allocations`). Found with
  `--runtime-stats` on W1b: **1.70 GB allocated per virtual second**. Per CPU bus access on `master`: a closure and
  delegate for the tag search, closures + delegates + boxed enumerators for the two locked-range searches, a marker
  object for the pause guard, a list + `Distinct` iterator (+ `Where` iterator on writes) in the register. Five small
  commits; hub (inline) 0.437 → 0.572 (+30 %), allocations → 122 MB per virtual second. The largest single step
  was not an allocation: skipping the locked-range lookup (lock + dictionary lookup by object + two searches) when
  no range was ever locked, +13 %. Locked ranges still work after `Save`/`Load` (checked by hand: the flag is
  serialized with the bus).
- **08:10** Final three-way run (pristine `master` / topics 1–6 / topics 1–7), see "Results". W1b reaches 2.17×
  with inline execution and 1.34× with no option. Correctness of the build with topics 6 and 7 (before the last
  commit of 7): determinism 14/14 identical to pristine `master`; NUnit 629 passed, 6 skipped; Robot 1181 of 1182
  (default execution mode; the failing one, `Zedboard.Should Ping Over Vmnet Helper`, needs a host helper and fails
  on pristine `master` too). `topic/bus-access-allocations` builds on its own on `master`.
- **08:50** Final build (topics 1–7): determinism 14/14 identical to pristine `master` (inline + idle 1 ms);
  NUnit 635: 629 passed, 6 skipped; Robot 1182 tests in the default execution mode: 1177 passed in the first run,
  4 failed with `[Errno 49] Can't assign requested address` (the host ran out of local ports: I had the
  determinism checks running at the same time — my mistake, not the code); the two affected suites pass alone
  (35/35). Remaining failure: `Zedboard.Should Ping Over Vmnet Helper` (needs a host helper; fails on pristine too).
- **09:40** H2 (Linux arm64 VM), final stack, see "Results": hub 0.155 → 0.533 with inline execution (3.45×),
  0.193 with no option (1.25×); Zedboard Linux 1.18×, HiFive Unleashed 1.16×, W2 1.12–1.14×.
  Pushed: tlib `topic/mark-tbs-dirty-walk`, infrastructure `topic/bus-access-allocations`, renode
  `topic/time-source-thread-tests`, `topic/perf-benchmarks`; `topic/integration` in all three forks.
  **State: plan done as far as it can be on this hardware.** Open: x86-64 numbers; the Linux boots are at
  1.14–1.27×, not 2×; `helper_prepare_block_for_execution` untouched; register framework and the remaining locks on
  the bus path (see "Open hot spots").

### Day 3 (2026-12-01): "more performance" — the aarch64 host backend and RISC-V TLB flushes

- **04:20** Profiled the three Linux boots on the final stack (H2, `perf`). Zedboard: `__ldl_mmu` 6.1 %,
  `__stl_mmu` 3.9 %, `helper_mark_tbs_as_dirty` 4.7 %, global memory lock 1.9 %; HiFive: `memset` from `tlb_flush`
  5.5 %, `temp_save` 7.6 %. Reading the callers led to **tlib's TCG backend for aarch64 hosts**
  (`tcg/aarch64/tcg-target.c`, "mvp version"): every immediate is MOVZ + 3 MOVK, every access to a field of the CPU
  state (so every guest register that is read or written back) is 4 instructions for the offset + a register-offset
  load/store, shifts/adds/compares with constants go through the temporary register, and **there is no inline TLB
  lookup: every guest load and store calls the softmmu helper**. The i386 backend has all of this. This also
  explains topic 6: on aarch64 hosts every store reached `helper_mark_tbs_as_dirty`; on x86-64 hosts only the
  slow-path ones do, so **topic 6 will gain much less on x86-64 than the numbers measured here**.
- **05:00** Backend, step by step on top of topics 1–7 (quick runs, n=3; the n=6 table follows): shortest immediates
  +6–14 %; immediate offsets for loads and stores another +5–10 %; immediate forms of shifts/add/sub/cmp/logic and
  constants as operands +1–3 %; inline TLB lookup Zedboard +27 %, HiFive +30 %, W2/PMU +4–5 %.
  Test for the emitters: `tools/perf/aarch64_backend_test` extracts the functions from `tcg-target.c`, calls them
  and **executes what they emit** (76 200 cases for the arithmetic and load/store forms; 230 000 checks for the TLB
  lookup: hits, misses, flag bits, alignment, three table offsets, 32/64-bit and little/big-endian guests).
  Mutation checks: five deliberate encoding errors are all caught (a sixth mutation only disabled an optimisation
  and rightly changed nothing but the instruction count).
- **05:40** The TLB test found an error in my first version, which the i386 backend has too: the comparison keeps
  the low bits of the address to reject unaligned accesses, but bit 2 of a TLB entry is the `TLB_ONE_SHOT` flag, so
  a 64-bit access at an address ≡ 4 (mod 8) matches an entry with that flag set and skips the helper (and with it
  the MPU check the flag exists for). Fixed for aarch64 by testing the alignment of 64-bit accesses separately
  (TST + CCMP). **The i386 backend is unchanged; worth an upstream report** (see decisions).
- **06:00** Semantics of the inline lookup. On a hit the helper isn't called, so (a) `mark_tbs_containing_pc_as_dirty`
  doesn't run: equivalent, because it only does something for pages that hold translated code of this CPU, and
  those have `TLB_NOTDIRTY` set and miss; (b) for guests with the old atomics (no hash table of stores, e.g. 32-bit
  Arm) the helper also cancels the reservations **other** cores hold on the address. The i386 backend skips that
  on a hit. To keep aarch64 hosts exactly as they are, stores of such guests keep calling the helper when several
  cores are registered (new flag in the TCG context, set from `atomic.c`). Loads are not affected.
- **06:20** Tried and rejected (within noise, n=3): emitting the `dmb` after guest stores only with several cores
  (W2 +0.3 %, PMU +0.1 %, Zedboard +0.4 %). Considered and rejected by reading: skipping the store-table
  bookkeeping around stores for guests that never read the table (32-bit Arm) — mixed machines (Cortex-A53 +
  Cortex-R5) need the stores of all cores recorded.
- **06:40** **RISC-V: 1.25 million full TLB flushes in the first 3 virtual seconds of the HiFive Unleashed Linux
  boot** (counted with a temporary build): 96 % from writes to `sstatus` that change SUM (Linux sets it before and
  clears it after every access to user memory), 2.5 % from MPP changing on MRET while MPRV is clear. Two commits:
  no flush for MPP while MPRV is clear; supervisor mode with SUM set gets the MMU mode of the reserved privilege
  level 2, so both sets of entries coexist (flush kept while MPRV is set, as machine mode shares one TLB for both).
  Quick run (n=3): HiFive 0.55 → 0.58 → 0.64. New Robot test `tests/unit-tests/riscv-sum.robot` (7 cases); it
  passes on the unchanged build too and fails as expected for two deliberate errors (stale entries after clearing
  SUM; no flush with MPRV).
- **07:15** Building the per-step snapshots for the n=6 runs; determinism for the last step is running.
- **07:40** Build with everything (incl. the callee-saved commit): determinism 14/14 identical to the build with
  topics 1–7. Robot, 1189 tests with `-j 6`: 15 failures, all `[Errno 49] Can't assign requested address` again —
  this time nothing else was running. The tests finish faster now and open more connections per second than macOS
  has local ports to recycle. The four affected suites pass alone (107/107); later runs use `-j 4`.
- **08:20** Per-step run (n=6, six workloads, nine builds), see "Results". Decisions from it: callee-saved registers
  **rejected** (W2 −0.8 % at low noise, nothing consistent elsewhere); `save_globals` kept (Cortex-A53 boot +12 %);
  the four "immediate operand" commits kept (+0.8–1.7 % at steady state, and the TLB lookup is emitted with them).
  HiFive: one unexplained outlier run in the "load/store offsets" column.
- **08:25** Final build = topics 1–7 + 8 (7 commits) + 10 + 9, tlib `bfd3c3ea`. Determinism **14/14 identical** to
  the build with topics 1–7 (and that one to pristine `master`, see day 2); the variant without the store gate
  (decision 9) is identical too for the Zedboard boot.
- **08:35** Robot on the final build, `-j 4`: **1187 of 1189 passed**, 1 skipped, 1 failed
  (`Zedboard.Should Ping Over Vmnet Helper`, needs a host helper, fails on pristine `master`). The 1189 include the
  7 new cases of `riscv-sum.robot`. NUnit not repeated: no C# change since the last run.
- **09:50** Final three-way run and comparisons (n=6), see "Results". Two findings that correct earlier statements:
  **(1) topic 6 is worth far less once topic 8 is applied** — +4 % on the hub, nothing measurable on the Linux
  boots. Its earlier +11–20 % came from the missing fast path of the aarch64 backend (every store called the
  helper); proposal 6 and the summary now say so. **(2) The Zedboard platform has one Cortex-A9, not two**, so the
  store gate of topic 8 (decision 9) is not exercised by any of my workloads and its cost is unmeasured; with and
  without it Zedboard measures the same (0.853 ± 0.012 / 0.846 ± 0.018), as it must.
- **10:00** Robot suites that do run multi-core 32-bit Arm or mixed machines (gate active): `zynqmp`, `zynqmp_linux`
  (4 × Cortex-A53 + 2 × Cortex-R5), `ARM_Cortex-R8`, `arm-signals-unit`: 51/51 pass.
- **10:15** RISC-V suites for topic 9, not part of the selection above: `riscv-isa-tests-1..3`,
  `riscv-arch-tests-1..6`, `BeagleV-Fire`, `BeagleV-StarLight`, `Icicle-Kit` (4 harts, Linux), `SiFive-FU540`
  (Linux), `Fomu` (RV32 Linux): 31/31 pass (three of them on a second, sequential run: the first hit the harness
  race `FileExistsError: … /logs` at start-up and never ran).
- **10:30** Every commit of `topic/aarch64-host-codegen` (7), `topic/riscv-sum-tlb` (2) and `topic/tcg-save-globals`
  (1) builds on its own on tlib `master`, without warnings. tlib has a `.clang-format`: my backend changes had four
  places that it formats differently (line breaks only); fixed in the commits they belong to. The file is identical
  to the measured one with all whitespace removed, the emitter tests pass, and the Zedboard and HiFive boots are
  bit-identical to the measured build.
- **10:40** Pushed: tlib `topic/aarch64-host-codegen`, `topic/riscv-sum-tlb`, `topic/tcg-save-globals`; renode
  `topic/riscv-sum-test`; `topic/integration` in all three forks (tlib `737a5785`, infrastructure `58173570c`,
  renode `81ba8ab2`).
- **12:00** H2 (Linux arm64 VM), final stack, n=6, see "Results": HiFive 2.12×, Zedboard 1.68×, Cortex-A53 boot
  1.52×, hub with inline execution 4.13× over pristine `master`. Emitter tests pass there (gcc, ELF).
  **State: done for this round.** Open: x86-64 (nothing measured; topic 8 does not apply there, topic 6 is worth
  much less than first reported); the cost of the store gate for multi-core 32-bit Arm guests (no workload);
  `helper_prepare_block_for_execution`; hand-offs between CPU threads and the time source in the default mode.


### Day 3, afternoon (2026-12-01): "work on the open hot spots"

(Times from file timestamps; the entries were first written with estimated times.)

- **14:15** Fresh profiles of the final stack on H2 (`perf`, five workloads). Cortex-A9 compute workload:
  `helper_prepare_block_for_execution` 15.0 % of all samples, `cpu_exec` 7.0 %, `helper_sub_cc` 5.8 %; Cortex-M MPU
  workload: hand-offs (`wake_up_q` 11.3 %, `ThreadNative_SpinWait` 9.6 %, `clock_gettime` 5.5 %), block preparation
  5.0 %, `helper_add_cc`/`helper_sub_cc` 4.4 %; Linux boots: .NET JIT 13–18 %, block preparation 2.7–3.4 %,
  translation (`tcg_*`) ~10 %, hand-offs 5–11 %.
- **14:20** Block preparation, attempt 1: the inline TCG fast path that lost before topic 8 (branch
  `perf/inline-block-header`), re-applied. Now +9–11 % on the Cortex-A9 workload, −2 % on the Cortex-M one (n=3).
  Rewritten three times to get the number of host instructions down (41 → 36 → 30 executed per block header, from
  ~46 with the helper): +8 % (W2) and +23 % (Cortex-A9), n=3.
- **14:35** Dumped the host code of translated blocks (temporary `TLIB_DUMP_TB`). A block with **one** guest
  instruction (`beq`) is 104–111 host instructions. Besides the header: every spill of a temporary to the TCG frame
  is 3 instructions (the frame is `temp_buf` in the CPU state at offset 0x20c30; the i386 backend has the frame on
  the stack), `exit_tb` is 7 (two 48-bit constants and an indirect branch), a helper call 4.
- **14:55** The inline header makes **Linux boots slower** (n=3: Zedboard 0.837 → 0.816, Cortex-A53 0.518 → 0.454):
  ~30 more TCG operations and three more basic blocks per translated block cost translation time.
- **15:00** `detall.sh`: 13 of 14 configurations identical with the inline header, **Zedboard differs** (298 832 319
  executed instructions instead of 298 832 228 after 3 s; PC, RAM and UART output identical).
- **15:25** Traced it (rolling hash over every block entry, lookup, chaining, translation and flush event in both
  builds, then a full dump of the first differing window). **Not a logic error: the translation cache (32 MiB at
  first) fills up at a different moment when blocks are larger, `tb_flush` runs at a different point, and the
  blocks that were cut at quantum ends are gone or back at different places afterwards.** Evidence: with a 128 MiB
  cache from the start (`[translation] min-tb-size`) the inline build is identical to the base, and **pristine
  `master` with an 8 MiB cache gives the same 298 832 319**. So the executed-instructions count of this workload
  depends on when the cache is flushed, in upstream too. Consequence for the method: compare builds that change the
  size of the generated code with a cache large enough not to be flushed (`RENODE_BENCH_EXTRA_ARGS="--config …"`,
  new in `renode_bench.py`).
- **15:36** Block preparation, attempt 2: **keep the helper, make it lean** (`env` passed instead of read through the
  GOT, the three uncommon cases in a function of their own so that the helper needs no stack frame, and the
  helper declares the instructions count of the block when no block-begin hook is registered, which removes three
  TCG operations per block). Four builds, n=3:

  | Workload | current | inline TCG | lean helper | lean helper + direct `BL` |
  |---|---|---|---|---|
  | W2 (Cortex-M MPU) | 3.038 ± 0.007 | 3.310 ± 0.026 | 3.256 ± 0.016 | 3.276 ± 0.007 |
  | Cortex-A9 compute, PMU on | 2.597 ± 0.015 | 3.194 ± 0.043 | 3.072 ± 0.015 | 3.110 ± 0.011 |
  | Zedboard Linux, 3 s | 0.823 ± 0.027 | 0.817 ± 0.025 | 0.911 ± 0.002 | 0.925 ± 0.043 |
  | Cortex-A53 Linux, 2 s | 0.508 ± 0.022 | 0.447 ± 0.011 | 0.541 ± 0.004 | 0.519 ± 0.015 |
  | HiFive Unleashed Linux, 3 s | 0.718 ± 0.051 | 0.664 ± 0.052 | 0.694 ± 0.060 | 0.692 ± 0.010 |

  The lean helper gets three quarters of the steady-state gain of the inline version and makes boots faster instead
  of slower (fewer TCG operations per block than today). It is host-independent C. **Inline version rejected.**
- **15:55** The rest of the aarch64 backend and two frontend items, stacked on the lean helper and measured step
  by step (n=3; "typical" where one of three runs was an outlier):

  | Step | W2 (Cortex-M MPU) | Cortex-A9 compute, PMU off | PMU on |
  |---|---|---|---|
  | current stack | 3.030 ± 0.010 | 2.648 ± 0.003 | 2.590 ± 0.014 |
  | + lean block preparation helper | 3.225 ± 0.025 | 3.122 ± 0.005 | 3.055 ± 0.013 |
  | + TCG frame on the host stack (spill: 1 instruction instead of 3) | 3.253 ± 0.018 | 3.147 ± 0.026 | 3.12 (typical) |
  | + `exit_tb` branches to the epilogue directly | 3.237 ± 0.016 | 3.171 ± 0.013 | 3.123 ± 0.009 |
  | + direct `BL` to helpers within ±128 MiB | 3.265 ± 0.022 | 3.191 ± 0.050 | 3.202 ± 0.011 |
  | + `not`, `neg`, `andc`/`orc`/`eqv`, `ext*`, `rot*` as single instructions | 3.278 ± 0.030 | 3.25 (typical) | 3.186 ± 0.012 |
  | + Arm: flags of add/sub/cmp/cmn inline instead of `helper_add_cc`/`helper_sub_cc` | **3.712 ± 0.043** | 3.354 ± 0.052 | 3.302 ± 0.015 |

  The backend steps are small one by one (as expected) and +2–5 % together; the flag helpers were worth +13 % for
  the Cortex-M workload.
- **15:57** Tried and dropped: saving only R27/R28/LR in the prologue. Operand constraints (`"r"` = R0–R30) are not
  masked with the allocatable set, so generated code can end up using R16, R17, R19, R20, … when R0–R15 are taken;
  the prologue is right to save them all.
- **15:58** `helper_try_exit_cpu_loop` is called after every guest instruction with a store (0.6–1.6 % self in the
  Linux boots, plus the call). Now generated as an inline test of `exception_index` that calls the helper only
  when an exception is pending. Needs a label per store instruction: falls back to the unconditional call when a
  block has used half of `TCG_MAX_LABELS` (512). (I suspected that upstream can run out of labels with many
  conditional Arm instructions in one block. It does not reproduce: 600 `ADDNE`/`ADDGT` in a row run fine on
  pristine `master`; Arm blocks end at 1 KiB page boundaries, i.e. after 256 instructions.)
- **16:05** Profile of the new stack (H2): for the Cortex-M workload in the default execution mode **the generated
  code is 12 % of all samples and the hand-off between the CPU thread and the time source more than a third**
  (`ThreadNative_SpinWait` 8.9 %, `wake_up_q` 8.9 %, `_raw_spin_unlock_irqrestore` 4.6 %, futex/mutex/condvar paths).
  Experiment (`RENODE_SPIN_US`, branch `dev/spin`): let `MonitorCondition.Waiter` spin for a bounded wall time
  before it blocks. n=3, default execution mode:

  | Workload | blocks at once (upstream) | spins ≤ 50 µs | spins ≤ 200 µs |
  |---|---|---|---|
  | W2 (Cortex-M MPU) | 3.757 ± 0.023 | **5.616 ± 0.031** | 5.619 ± 0.036 |
  | Cortex-A9 compute | 3.368 ± 0.046 | **5.039 ± 0.024** | 4.79 ± 0.43 |
  | Zedboard Linux, 3 s | 1.001 ± 0.025 | 1.028 ± 0.018 | 1.140 ± 0.004 |

  More of the same experiment (n=3), and the existing alternative, `emulation
  SetGlobalSerialExecutionOnTimeSourceThread true` (topic 2), which needs no spinning:

  | Workload, default execution mode | blocks at once | spins ≤ 50 µs | spins ≤ 200 µs | topic 2, no spinning |
  |---|---|---|---|---|
  | W2 (Cortex-M MPU) | 3.757 ± 0.023 | 5.616 ± 0.031 | 5.619 ± 0.036 | **6.200 ± 0.011** |
  | Cortex-A9 compute | 3.368 ± 0.046 | 5.039 ± 0.024 | 4.79 ± 0.43 | **5.410 ± 0.005** |
  | Zedboard Linux, 3 s | 1.001 ± 0.025 | 1.028 ± 0.018 | 1.140 ± 0.004 | **1.161 ± 0.046** |
  | HiFive Unleashed Linux (5 harts in parallel) | 0.779 ± 0.071 | 0.839 ± 0.076 | 0.85 ± 0.16 | not applicable |
  | 4 × Cortex-A53 Linux (parallel) | 0.567 ± 0.036 | 0.564 ± 0.009 | 0.541 ± 0.015 | not applicable |
  | BLE pair, parallel, default quantum | 12.8 ± 1.3 | 25.3 ± 2.2 | **30.4 ± 0.6** | (serial only) |
  | nRF52840 + STM32H753 hub, parallel | 0.727 ± 0.004 | 0.666 ± 0.003 | 0.783 ± 0.004 | (serial only) |

  **Conclusions.** (1) For a single CPU the hand-off costs 40 % of the capacity in the default mode, and topic 2
  removes it without keeping a second core busy: this is the strongest argument so far for making it the default
  for emulations with one CPU (decision 1). (2) Spinning is not something to propose as a change of the default:
  upstream chose to block on purpose (8a9ad433d, "Block instead of yielding on a loaded host"), it keeps a core busy,
  and outside of the BLE pair the gain is mixed (hub −8 % with 50 µs, Cortex-A53 −5 % with 200 µs). It is, however, the
  measured size of the regression that commit caused for small quanta on an idle host (decision 3): a *bounded*
  spin (no yields, at most 200 µs) gets ×2.4 back for two machines. I left it as an experiment (infrastructure
  branch `dev/spin`, local only).
- **16:20** x86-64: tried to get an x86-64 Linux machine through OrbStack; provisioning hung for 20 minutes
  (Rosetta for macOS is not installed on this Mac: `arch -x86_64 /usr/bin/true` fails). Installing Rosetta is a
  system change with a licence prompt, so I did not. Machine deleted again. x86-64 stays unmeasured.
- **16:25** Clean commits: tlib `topic/block-preparation-helper` (1), `topic/aarch64-host-codegen-2` (4, on top of
  `topic/aarch64-host-codegen`), `topic/arm-inline-add-sub-flags` (1), `topic/inline-exit-check` (1); all on
  `topic/integration`, whose tree is identical to the measured one. n=6 runs started (steps, then master / topics
  1–10 / all).
- **16:27** While the n=6 runs occupy the machine (nothing else may run), written but not built yet: a lookup of the
  next block from generated code (tlib branch `dev/goto-ptr`, local). `gen_exit_tb_no_chaining`, the one place
  that emits `exit_tb(0)`, calls a helper that performs the tests of the inner loop of `cpu_exec` (pending
  interrupt request, exception, exit or restart request, MMU fault, Cortex-M exception return, instructions left)
  and the jump cache lookup of `tb_find_fast`, and returns the host code of the next block or NULL; the generated
  code jumps there with the existing `jmp` operation (implemented in the i386 and 32-bit Arm backends, a stub in
  the aarch64 one until now) or returns to the main loop as before. The sequence of executed blocks is the same
  by construction. Expected: about a third of the cost of a round trip, +2–3 % for Zedboard and the Cortex-A9
  workload.
- **17:13** n=6 of the whole stack step by step (H1, `perf-results/h1-master-steps3.jsonl`; each row adds one commit
  to the row above):

  | Step | W2 (Cortex-M MPU) | Cortex-A9, PMU off ¹ | Cortex-A9, PMU on ¹ | Zedboard Linux | Cortex-A53 Linux | HiFive Linux |
  |---|---|---|---|---|---|---|
  | topics 1–10 | 3.034 ± 0.013 | 2.652 | 2.587 | 0.845 ± 0.021 | 0.487 ± 0.017 | 0.670 ± 0.049 |
  | + lean block preparation helper (topic 11) | 3.262 ± 0.028 | 3.107 | 3.076 | 0.908 ± 0.008 | 0.497 ± 0.019 | 0.651 ± 0.087 |
  | + TCG frame on the stack | 3.267 ± 0.013 | 3.149 | 3.116 | 0.903 ± 0.031 | 0.540 ± 0.024 | 0.685 ± 0.041 |
  | + direct branch in `exit_tb` | 3.290 ± 0.013 | 3.165 | 3.117 | 0.903 ± 0.040 | 0.518 ± 0.019 | 0.701 ± 0.048 |
  | + direct `BL` to helpers (topic 12 complete) | 3.316 ± 0.011 | 3.219 | 3.112 | 0.975 ± 0.036 | 0.516 ± 0.008 | 0.691 ± 0.016 |
  | + `not`/`neg`/`andc`/`ext`/`rot` — **rejected** | 3.313 ± 0.007 | 3.228 | 3.168 | 0.983 ± 0.023 | 0.539 ± 0.028 | 0.722 ± 0.059 |
  | + Arm flags inline (topic 13) | 3.779 ± 0.023 | 3.377 | 3.318 | 0.978 ± 0.056 | 0.554 ± 0.041 | 0.745 ± 0.075 |
  | + inline exception check after stores — **rejected** | 3.761 ± 0.032 | 3.379 | 3.311 | 0.984 ± 0.040 | 0.532 ± 0.028 | 0.703 ± 0.051 |

  ¹ Medians: this workload has an occasional slow run (2.6–3.0), six in these 96 runs.

  **Two changes do not beat the noise and are dropped**, as the rules demand:
  - the inline exception check after stores: no workload moves by more than its standard deviation;
  - the additional aarch64 operations: within noise here, and in a second, direct comparison on the two 64-bit
    Linux boots in serial execution (n=8): HiFive 0.608 ± 0.026 → 0.593 ± 0.015, Cortex-A53 0.503 ± 0.014 →
    0.510 ± 0.016. Fewer host instructions, but not measurably faster. Kept locally (`dev/aarch64-optional-ops`,
    with its 10 320 executed emitter tests in `perf-results/aarch64-optional-ops-tests.patch`) in case the rest of
    such a series (`movcond`, `deposit`, `bswap`) is wanted for its own sake.

  The integration branch is now topics 1–10 + 11 + 12 (three commits) + 13; the final three-way run and the
  verification run on that build.
- **18:33** Final three-way run (n=6, `perf-results/h1-master-final3.jsonl`, table in "Results") and verification of
  the final build (tlib `topic/integration` `292abc36` = topics 1–10 + 11 + 12 + 13):
  - **Bit-identical** to the build of this morning (topics 1–10) on all 14 configurations, both with the default
    translation cache and with 128 MiB from the start.
  - Emitter tests of the aarch64 backend: 76 200 cases and 229 500 TLB lookup checks, 0 failed.
  - Robot, `-j 4`, 117 files (`tests/unit-tests/*.robot` and the platform suites listed in proposal 8): 1192 tests,
    1185 passed, 1 skipped, 6 failed: `Zedboard.Should Ping Over Vmnet Helper` (needs a host helper, fails on
    pristine `master` too), two that hit the harness race at start-up (`FileExistsError … /logs`; both suites pass
    when run again alone) and the three cases of my new `arm-arithmetic-flags.robot`, **which were errors in the
    test**: the operand list was split wrongly, the assembler needs a triple for a Cortex-A, `msr cpsr_nzcvq` is
    not accepted, and a program ending in `b .` leaves the CPU parked for the following runs (on pristine `master`
    as well; the test now single-steps like `arm-ge-flag.robot`). The corrected test passes on the final build
    and on pristine `master`, and fails in all three cases on each of two deliberately wrong builds (CF of
    subtractions inverted; VF of additions computed as for subtractions).
  - Robot, the suites outside of that selection that matter here (`riscv-isa-tests-1..3`, `riscv-arch-tests-1..6`,
    `SiFive-FU540`, `Icicle-Kit`, `BeagleV-StarLight`, `BeagleV-Fire`, `Fomu`, `zynqmp`, `zynqmp_linux`,
    `ARM_Cortex-R8`, `arm-signals-unit`): 82 of 82 pass.
  - Each of the five new commits builds on its own (on tlib `master`, the backend ones on top of topic 8) without
    warnings.
  - **x86-64, compile only:** tlib at `topic/integration` builds with the i386 backend for an x86-64 target
    (`-DHOST_ARCH=i386`, Arm, Cortex-M, AArch64 and RV64 guests) without warnings. Nothing was run.
  - A mishap on the way: two verification chains ran at once for a few minutes and built in the same tree (an
    earlier queued one that I believed dead). Both stopped, the snapshot removed, everything above is from a single
    clean run afterwards.
- **18:33** Pushed: tlib `topic/block-preparation-helper` (`e180b56b`), `topic/aarch64-host-codegen-2` (`6721fd94`),
  `topic/arm-inline-add-sub-flags` (`9b65fd5f`); renode `topic/arm-arithmetic-flags-test` (`5667c4c5`);
  `topic/integration` in all three forks (tlib `292abc36`, infrastructure `6c57e39e7`, renode `ad1e5b10`).
- **19:00** (since 18:30) Two more experiments on the main-loop hot spot.
  **Lookup of the next block from generated code** (`dev/goto-ptr2`): built, Zedboard boot bit-identical. n=3:
  Cortex-A9 compute 3.370 ± 0.010 → 3.577 ± 0.007 (+6 %), with the PMU on 3.269 → 3.492 (+7 %); W2 3.736 → 3.724
  (Cortex-M: every function return set `can_do_exception_return` and went to the main loop; handled in a second
  version); Zedboard 0.991 ± 0.032 → 0.989 ± 0.036, HiFive and Cortex-A53 within noise. Counters in the helper
  explain the Zedboard result: of 26 million lookups in the first 3 s, 18.8 million find the next block, **6.7
  million miss the jump cache**, 0.4 million see a pending interrupt request.
  **Why they miss: the TLB is flushed 74 801 times in those 3 s, and 74 194 of the flushes are writes to the domain
  access control register** (DACR, `set_c3`), which `tlb_flush` follows unconditionally; the jump cache is cleared
  with the TLB. Linux toggles the user domain in the DACR on every kernel entry and exit and around every access to
  user memory (software PAN) — the Arm counterpart of RISC-V `SUM` (topic 9). Over the first 8 s it is 543 975
  flushes, 99.9 % from the DACR, about 94 000 per virtual second once user space runs.
  Upper bound, with the flush simply removed (incorrect, guest still boots): Zedboard first 3 s 0.983 ± 0.039 →
  1.057 ± 0.049, **seconds 4–8: 3.046 ± 0.015 → 3.541 ± 0.047 (+16 %)**.
  **Implemented properly as topic 14** (`topic/arm-domain-access-tlb`): two sets of TLB entries (MMU modes), one per
  DACR value, switched instead of flushed; a third value takes over the unused set. n=3: 1.049 ± 0.045 and
  **3.527 ± 0.019**, i.e. the upper bound. Zedboard boot bit-identical. New `arm-domain-access-control.robot` (4
  cases) passes with it and on pristine `master`, fails on the upper-bound build (4 of 4) and on a build that
  switches sets without checking the value of the other one (the case with three values).
- **19:34** Topic 14, n=6 (`perf-results/h1-master-topic14.jsonl`): Zedboard Linux first 3 s 0.999 ± 0.030 →
  1.074 ± 0.023, seconds 4–8 3.038 ± 0.020 → **3.528 ± 0.056** (+16 %), the same with inline execution 3.719 ± 0.027
  → 4.597 ± 0.138 (+24 %); Cortex-A9 compute and W2 unchanged. Verification of tlib `topic/integration` `cbc8e944`:
  all 14 configurations bit-identical to the build without topic 14 (default and 128 MiB cache); Robot 1196 tests:
  1194 pass, 1 skipped, 1 failed (vmnet helper); RISC-V and multi-core suites 82 of 82 (one after a second run of
  its suite alone: harness race); builds alone on `master` and for an x86-64 target without warnings. Pushed: tlib
  `topic/arm-domain-access-tlb` (`38fc1034`), renode `topic/arm-domain-access-test` (`54ef7e8b`), `topic/integration`
  (tlib `cbc8e944`, infrastructure `9b77cec54`, renode `a5b1e348`).
- **19:43** Lookup of the next block from generated code, again on top of topic 14 (n=3, `dev/goto-ptr3`, with
  ordinary Cortex-M returns handled in the helper): no longer worth anything outside the Cortex-A9 compute loop
  (+3–4 %) and slower for the Cortex-A53 boot (−8 %). **Rejected**; numbers under "Tried and rejected". RISC-V
  `sfence.vma`: counted ~7 000 flushes per hart in the first 3 s of the HiFive boot and fewer afterwards: left alone.
  Started the three-way run on H2 (VM build of tlib `cbc8e944`).
- **20:34** H2 (Linux arm64 VM), all fourteen topics, n=6 (`perf-results/h2-master-final4.jsonl`, table in
  "Results"): HiFive 2.23×, Zedboard 1.88× (first 3 s) and 1.60× (seconds 4–8), Cortex-A53 boot 1.63×, W2 1.43×,
  Cortex-A9 compute 1.47×, hub with inline execution 4.41× over pristine `master`; single machines with inline
  execution 6.0× (W2) and 4.2× (Cortex-A9). Emitter tests pass there.
  **State: done for this round.** New since this morning: topics 11–14 (pushed, with proposals and tests);
  rejected with numbers: inline block header, inline exception check, optional aarch64 operations, lookup of the
  next block from generated code, spinning hand-offs, RISC-V `sfence.vma`. Open: x86-64 (decision 12), topic 2 as
  the default for one CPU (decision 13), and the items under "Open hot spots".
- **22:37** (from 20:55) **Topic 2 made the default**, as decided by the user: `ExecuteSinksOnTimeSourceThread = true`
  (infrastructure `topic/time-source-thread-default`, one commit on top of topic 2; on `topic/integration` as
  `e21fa3e40`). Verification of that build against the one without it: all 14 configurations bit-identical (default
  and 128 MiB cache); NUnit 635 tests: 629 pass, 6 skipped; Robot 1196 tests: 1194 pass, 1 skipped, 1 failed (vmnet
  helper). RISC-V and multi-core suites, `-j 2`: `Icicle-Kit.Should Boot Linux` timed out once waiting for
  "Starting network" (plus the usual start-up race in another suite). It passes 3 of 3 when the suite runs alone.
  Repeated six times under load (three Linux suites in parallel) **with and without the default**: no failure of
  that test in either; `BeagleV-Fire.Should Boot Buildroot From SD Card` failed 1 of 6 with and 3 of 6 without,
  `Icicle-Kit.Should Flush Instruction Caches Concurrently` once without. These multi-hart Linux boots are flaky
  under host load regardless of the default (they run their harts in parallel, where the default does not apply).
  n=6 without any option (`perf-results/h1-master-final5.jsonl`, table in "Results"): W2 3.777 → 6.206, Cortex-A9
  3.39 → 5.40, Zedboard 1.071 → 1.244 and 3.598 → 4.563, hub serial 20 µs 0.392 → 0.729, BLE pair serial 20 µs
  0.951 → 9.360; HiFive and Cortex-A53 SMP unchanged.
- **22:37** Rosetta installed on request (`softwareupdate --install-rosetta --agree-to-license`); x86-64 OrbStack
  machine `renode-x64` (Ubuntu 24.04, .NET 10.0.404) set up; builds of pristine `master` and of the full stack
  started there.
- **23:21** x86-64 under Rosetta (`renode-x64`): `master` and the full stack build; all 14 configurations
  bit-identical between them; Robot selection 122 of 124 (1 skipped, 1 needs a TAP device); indicative timings
  in "Results". While choosing the suites I found that two names in the lists of proposals 6–10
  (`HiFive_Unleashed`, `STM32H7`) are not files in `tests/platforms` (the shell pattern had silently matched
  nothing); removed from the texts. HiFive Unleashed is covered by `SiFive-FU540`, which ran with the RISC-V suites.
  **State: done.** Topic 2 is the default on `topic/integration`; x86-64 needs real hardware for real numbers.

### Day 4 (2026-12-02): a real x86-64 host (H3)

- **07:20** You gave me SSH access to a Ryzen 9 5950X running CachyOS (H3). Checked the environment read-only
  first (another test of yours was running), started on your go. I stay on the Mac and drive H3 over SSH;
  everything long runs in `tmux` there (`h3/run.sh`, `h3/wait.sh`; the scripts are local, not in the repository,
  because they contain the address of the machine).
- **07:24** Set-up: `tmux` from the package manager (the only system change), .NET 10 SDK, a Python environment
  and the sources under `~/renode-perf`. The login shell there is fish, so scripts go to `bash` explicitly.
  Pristine `master` and `topic/integration` build without warnings with GCC 16.2 and CMake 4.5, in about a minute
  each.
- **07:34** Bit-identity, pristine `master` against the full stack: 28 of 28 (14 configurations, two translation
  cache sizes).
- **08:17** Benchmarks, n=6, three columns (`perf-results/h3-master-final.jsonl`): the full stack is faster
  than `master` on every workload, 1.11× (Cortex-A53 boot) to 7.8× (BLE pair, 10 µs). Table in "Results".
- **08:17–10:50** Unit tests 629/635 (6 skipped). Robot: 1 199 tests, 1 196 pass, 1 skipped, 2 fail (TAP;
  `signal_handling`, which fails on `master` there too). RISC-V and multi-core suites 83 of 84 (TAP).
  **Lost 2 h 20 min here:** `Zedboard.Should Ping Over TAP` made Renode call `pkexec`, which waited for a
  password, and my waiter only watched for the end of the run. Fixed both: TAP tests are excluded on H3, and
  the waiter reports a stall when nothing is written for 15 minutes.
- **10:57–12:40** Each topic alone on `master`: 12 builds, 7 + 6 workloads, n=6
  (`h3-master-topics-tlib.jsonl`, `h3-master-topics-infra.jsonl`). Clear on x86-64: 1, 2, 3, 5, 7, 9, 13, 14.
  Small and not separated from the noise of `master` there: 4, 10, 11. Nothing: 6. Not applicable: 8, 12.
  The noise of `master` in the default mode is larger on this host than the rule of "Method" assumes (a topic
  that cannot affect a workload shows up with +6 % once), so the small ones need a comparison on top of the
  full stack; the branches for that (the full stack with one topic reverted, `dev/minus-N` in the local tlib
  tree) are prepared.
- **12:41** With an x86-64 host the suspected bug of decision 10 could be tried: wrote
  `riscv-pmp-partial-page.robot`; on pristine `master` on H3 the four cases with an unaligned 8-byte access
  fail (no trap), the three controls pass; on arm64 all seven pass. So on x86-64 hosts such accesses skip the
  PMP check and the alignment trap. Fix candidate: `TLB_ONE_SHOT` from bit 2 to bit 7.
- **12:43** H3 stopped answering in the middle of the test run of the fix. You told me something else had
  crashed it. All results had been copied to the Mac before; only that test run was lost.
- **12:45–13:05** On the Mac instead: the first version of the fix broke `mpu.robot` and `hifive1-pmp.robot`
  (`get_page_addr_code` relied on the flag being below `IO_MEM_ROM`); with the flag masked there, 36 of 36
  protection tests pass and all 28 comparisons are bit-identical on the arm64 full stack. Added a Cortex-M case
  (a `vldr` of a double from a small no-access region) and two flag bits to the emitter test of proposal 8.
  Text: `perf-proposals/15-tlb-one-shot-flag.md`.
  **State: H3 is offline.** Open for when it is back: the run of the fix and of the Cortex-M case on x86-64, the
  comparison with one topic removed at a time, and profiling for hot spots of the i386 backend path.
- **13:10–14:00** You asked whether the fix can be tested under Rosetta: yes, it is a correctness test. In
  `renode-x64`: pristine `master` fails the four RISC-V cases and the Cortex-M case (28 of 33 pass); `master`
  with the fix passes 33 of 33; the 14 configurations are bit-identical between the two with both cache sizes.
  Pushed `topic/tlb-one-shot-flag` (tlib `226f7ad3`) and `topic/partial-page-protection-test` (renode
  `2216510d`), and added both to `topic/integration` (renode `19b58470`, infrastructure `ce09e23a`, tlib
  `ac07905b`). **State:** H3 still offline; open there: the fix on real hardware, one topic removed at a time,
  profiling.

### Day 4, afternoon (2026-12-02): "more performance for arm64 and x86 hosts" while H3 is offline

- **14:20** You decided the Rosetta result is enough for the fix of proposal 15 (already pushed), and asked for
  more performance work for both host types while H3 is away. New profile of the full stack on H2 first.
- **14:40** Experiment: guest registers kept in host registers across guest memory accesses. Upper bound +1 %;
  rejected (see "Tried and rejected").
- **15:00** The profile of the hub workload has 60 % of its samples in C#: register framework 20 %, bus 15 %,
  thread-local storage and locks 15 %. Started with the register framework.
- **15:10–16:10** Registers: masks computed once, fields without callbacks skipped. First result: **4 % slower**,
  reproducibly, with bit-identical guest results. Bisected to `ReadInner`; the machine code (`DOTNET_JitDisasm`)
  showed the `List<T>` enumerators of the remaining loops kept in memory. With arrays for the loops: +15 %.
  Split into three commits and measured each (n=6): +11 %, +15 %, +21 % on the hub; other workloads unchanged.
- **16:20–17:00** Verification of topic 16: unit tests 629 of 635 (6 skipped), Robot 1 427 tests with 2 failures
  that belong to this host (`libgdiplus` missing, vmnet helper), 14 of 14 configurations bit-identical. Pushed
  `topic/register-access` (infrastructure `8296b551a` on `topic/integration`, renode `dc88719e`).
- **16:30** `cpu_handle_mmu_fault` is 4.3 % of the hub profile. Counters in a debug build: 1.3 million TLB
  refills per second of host time on the STM32, 135 flushes in total; the refills alternate between
  `0x40004400` (USART) and `0x08004438` (literal pool), which share a TLB entry (1 KiB pages, 256 entries).
- **16:45–17:35** Victim TLB as in QEMU (topic 17). Bit-identical on all 14 configurations (H2). Hub +6.6 %
  (n=6), but the MPU workload −0.8 % (n=8, both modes): every refill searched the victim TLB. With a flag "used
  since the last flush" the MPU workload is back to equal and the hub stays at +6 % (n=8). New Robot test
  `tlb-conflict.robot` (self-modifying code and a PMP change, each through an evicted translation).
- A measuring trap found on the way: with capacities above 10, the measured window is shorter than the 60 ms
  for which the monitor's socket writer thread spins after the benchmark command was echoed
  (`SocketServerProvider.WriterThreadBody`), so that thread shows up with 30–60 % of the samples of such a
  profile. It runs on another core and does not change the capacity.
- **17:40–17:55** Verification of topic 17: Robot 1 429 tests with the same 2 host failures, 28 of 28 comparisons
  bit-identical. Checked the new test against a deliberately broken victim TLB: the PMP case failed as it
  should, **the self-modifying-code case passed**, because tlib's slow-path stores look for code themselves;
  changed it so that the store to the code uses the fast path, after which both cases fail on the broken build
  and pass with and without the real change. Pushed `topic/victim-tlb` (tlib `60235078`),
  `topic/victim-tlb-test` (renode `48cef67e`) and `topic/integration` (renode `8cd7d0e6`, infrastructure
  `fa4333423`, tlib `7940fc16`).
  **State:** topics 16 and 17 are done and integrated; proposals 16 and 17 written. Not measured on x86-64 (H3
  offline). Still open for H3: the comparison with one topic removed at a time, profiling of the i386 path,
  numbers for 16 and 17.

### Day 4, evening (2026-12-02): "grind some more"

(In order; finished at 23:00. I did not note the times of the steps.)

- `NativeBinder`: imports whose signature needs no marshalling are called with an unmanaged `calli` from
  one dynamic method instead of through three delegates. BLE pair +3 % at 20 µs and at 10 µs (n=6), hub and MPU
  workload unchanged. A cheaper `ExceptionKeeper.ThrowExceptions` on top: within noise, dropped.
- Verification of topic 18: 14 of 14 configurations bit-identical. Robot 1 429 tests: the 2 host
  failures and 2 more with `FileExistsError` in the setup (two jobs of the test runner creating the results
  directory at the same time; I ran builds in parallel, which made the start slow); both suites pass alone.
  Pushed `topic/native-direct-calls` (infrastructure `7221c9379`).
- New profile of the BLE pair on H2: guest code (tlib and generated code) is 6 % of the samples, locks
  29 % inclusive, `_dl_tlsdesc_dynamic` 17.9 %. The locks are about 20 sites of 0.4–3 % each; nothing to take out
  on its own.
- Profiles of the compute workloads on H2: the block header helper is 15 % (MPU workload) and 24–25 %
  (Cortex-A9) of all samples, as much as the generated code. Written up under "Open hot spots" with the two ways
  to go on; not started, because the larger one changes the meaning of tlib's instruction counters.
- `_dl_tlsdesc_dynamic`: `libcoreclr.so` is loaded with `dlopen`, has 504 bytes of TLS, and
  glibc's surplus for such libraries is 512 bytes by default, so every lock and thread-static access of the
  runtime calls into the dynamic linker. With `GLIBC_TUNABLES=glibc.rtld.optional_static_tls=4096` the function
  is gone from the profiles and the hub is +10 % in three series on H2; 16 KiB and 128 KiB are no better. The BLE
  pair is too noisy in the VM to tell (sd 5–8 %). Put into `tools/common.sh` and the launcher template of the
  packages for aarch64 Linux (topic 19); Robot in the VM with it: 263 tests, 1 failure (`libgdiplus`).
  Pushed `topic/linux-arm64-static-tls` (renode `f54fb166`) and `topic/integration` (renode `3e5de619`,
  infrastructure `88d50081f`, tlib unchanged).
- Last: `icount` next to `dirty_flag` in `TranslationBlock` (one cache line instead of two per block entry):
  within noise on six workloads (n=6), rejected.
  **State:** topics 18 and 19 done and integrated, proposals written. For H3 when it is back: numbers for 16, 17
  and 18, a profile to see whether `__tls_get_addr` matters there the way `_dl_tlsdesc_dynamic` does on arm64,
  the comparison with one topic removed at a time, profiling of the i386 path.

### Day 5, morning (2026-12-03): "try out both approaches" (the block header)

(In order; finished at 09:00. I did not note the times of the steps.)

- (b) Cheaper counting: `instructions_count_value` is increased when a block is entered,
  `instructions_count_declaration` says how much of it is pending, the total is derived
  (`instructions_count_total_base`). A substitution of variables, all readers go through two inline functions.
  14 of 14 configurations bit-identical. First series (n=5): MPU workload +2.5 %, Cortex-A9 +4.2 %.
- (a) `block_header` TCG operation for the aarch64 backend, on top of (b) and, as a second branch, with the
  present counting. First build aborted in the register allocator (a constant temporary created before a label
  is dead after it); fixed. 14 of 14 bit-identical. Compute: +7 % with (b), +4 % alone for Cortex-A9, nothing
  for the MPU workload. Boots: 5–10 % slower in both variants.
- Boots with a 128 MiB translation cache: within noise for all builds, so the loss is the cache filling sooner.
  A variant with a four-instruction slow path emitted by the backend (blocks 60 instead of 100 bytes larger):
  Zedboard still −5 %. (a) rejected; branches `dev/header-op`, `dev/header-op-only` kept locally.
- Final series for (b), n=8: MPU workload 6.256 ± 0.038 → 6.405 ± 0.021, Cortex-A9 medians 5.430 → 5.689 and
  5.270 → 5.527 (PMU on); hub and boots within noise. In three of four Cortex-A9 series one run of eight was
  15 % low, with either build.
- Robot on the build with (b), 1 429 tests: the 2 host failures and `VirtIO.Should Boot` /
  `Should Be Persistent` (terminal tester gave up during the boot); the VirtIO suite passes alone 4 times of 4.
  It did not fail in the earlier full runs, so I cannot rule out that it is more than load.
- Topic 20: tlib `topic/block-instructions-count` (`05b51738`, builds on its own), on `topic/integration`
  (tlib `9bd88832`, infrastructure `98ee23eeb`, renode `fc945b63`; the build is byte-identical to the measured
  one). Proposal 20 written.
