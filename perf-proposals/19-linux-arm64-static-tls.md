# Proposal 19 (renode, launcher scripts): aarch64 Linux hosts, let the .NET runtime's thread-local data into the static TLS area

Branch: `dwzg/renode` `topic/linux-arm64-static-tls` (1 commit on `master` 71b928b3, independent). **aarch64 Linux
hosts only.** No change of Renode's code. The commit message needs the issue number.

## Issue

**Title:** aarch64 Linux: 10–18 % of the time is spent in glibc's `_dl_tlsdesc_dynamic`

Profiles on Linux arm64 (Ubuntu 24.04, glibc 2.39, .NET 10) show `_dl_tlsdesc_dynamic` from `ld-linux-aarch64.so.1`
at the top:

| Workload | `_dl_tlsdesc_dynamic` |
|---|---|
| BLE pair (2 × nRF52840), serial execution on the time source thread, 20 µs | 17.9 % of all samples |
| nRF52840 + STM32H753 UART hub, same settings | 10 % |
| MPU-heavy Cortex-M | 3.9 % |

The callers are `Monitor_TryEnter_FastPath`/`Monitor_Exit_FastPath` (every `lock`), the thread-static helpers of
the runtime and the `_ex` wrappers of tlib.

The reason: on aarch64, code in a shared library reads a thread-local variable through a TLS descriptor. For a
library loaded with `dlopen` the descriptor resolves to `_dl_tlsdesc_dynamic`, a function that looks the block
up, unless glibc can place the library's block in the surplus of the static TLS area; then it resolves to
`_dl_tlsdesc_return`, which only returns an offset. The surplus for this is 512 bytes by default
(`glibc.rtld.optional_static_tls`). `libcoreclr.so` is loaded with `dlopen` by the .NET host and has a TLS segment
of 504 bytes (`readelf -l`); it does not get into the surplus, so every lock and every thread-static access of
the runtime pays for the lookup.

## PR description

**Title:** tools: Give glibc room for the .NET runtime's thread-local data on aarch64 Linux

`tools/common.sh` (used by `renode` and `renode-test`) and the launcher template of the packages
(`tools/packaging/linux/renode-dotnet-template`) set

```
GLIBC_TUNABLES=glibc.rtld.optional_static_tls=4096
```

on aarch64 Linux. Other tunables the user has set are kept, and if the user has set this one, nothing is changed.
glibc versions that do not know the tunable (before 2.32) and other C libraries ignore it.

4096 is enough for the runtime (`libcoreclr.so` 504 bytes, `libclrjit.so` 128, `libSystem.Native.so` 8). The copies
of tlib (5 000 bytes each, for the `jmp_buf`s of the `_ex` wrappers) do not fit and stay as they are; larger values
made no measurable difference (table below). The cost is 4 KiB of address space per thread.

Not covered: the launcher of the `.deb`/`.rpm` packages (built from the first ten lines of the template) and the
portable package, which starts without a script. For the portable package the variable would have to be set by
the user or by a small wrapper; I left both to you.

### Numbers

Linux arm64 (Ubuntu 24.04 VM on an Apple M1, 7 vCPUs), .NET 10, build with proposals 1–18, the same binaries with
and without the variable, capacity, mean ± sd, runs interleaved (`perf-results/h2-master-static-tls.jsonl`):

| Workload | default | 4096 | 16384 | 131072 |
|---|---|---|---|---|
| nRF52840 + STM32H753 UART hub, serial, 20 µs (n=6) | 0.825 ± 0.021 | **0.919 ± 0.032 (+11 %)** | 0.941 ± 0.026 | 0.925 ± 0.015 |
| same, another series (n=6) | 0.809 ± 0.014 | | | 0.889 ± 0.037 (+10 %) |
| MPU-heavy Cortex-M (n=6) | 9.08 ± 0.08 | | | 9.32 ± 0.19 |
| Zedboard Linux, first 3 s (n=6) | 1.075 ± 0.027 | | | 1.080 ± 0.026 |
| HiFive Unleashed Linux, first 3 s (n=6) | 0.569 ± 0.029 | | | 0.578 ± 0.026 |
| BLE pair, serial, 20 µs (n=8) | 16.4 ± 0.8 | | | 17.1 ± 1.1 |
| BLE pair, serial, 10 µs (n=8) | 8.80 ± 0.65 | | | 8.72 ± 0.66 |
| BLE pair, default settings (n=8) | 2.515 ± 0.067 | | | 2.539 ± 0.064 |

So: **+10 % for the guest that spends its time in peripheral accesses** (each takes several locks), in three series.
Everything else is within noise; for the BLE pair the VM is too noisy (sd 5–8 %) to show an effect of a few
percent either way, although the profile changes as expected: `_dl_tlsdesc_dynamic` (17.9 %) is gone and
`_dl_tlsdesc_return` appears with 5.1 % (hub: 10 % → 2.4 %).

Limits of the measurement: one machine, and a VM. A run on a real aarch64 Linux host (Graviton, Ampere, a
Raspberry Pi) would be worth having before this is merged.

x86-64 Linux is not touched: shared libraries there call `__tls_get_addr` instead of using descriptors, and the
tunable has no effect on that. Whether TLS lookups matter there has to be seen in a profile on the x86-64 host
(not available at the moment).

### Testing

- The scripts: variable set on aarch64 Linux; another tunable of the user is kept and this one appended; a value
  of the user for this tunable is left alone; nothing is set on macOS; `set -u` in the callers still works.
- Robot in the Linux arm64 VM through `renode-test` with the changed `tools/common.sh` (58 suites: all of
  `tests/peripherals`, `pmp`, `mpu`, and the nRF52840, Zedboard, SiFive FU540 and ARMv8-A Linux platform suites;
  263 tests, TAP tests excluded): 1 failure, `ST7789.Scroll Area Should Move On Scroll Start Address Increment`,
  because `libgdiplus` is not installed in the VM.
