# Proposal 16 (infrastructure): cheaper reads and writes of peripheral registers

Branch: `dwzg/renode-infrastructure` `topic/register-access` (3 commits on top of `topic/bus-access-allocations`,
proposal 7, because both touch `PeripheralRegister.ReadInner`/`WriteInner`). The commit messages need the issue
number. Host-independent (C# only).

## Issue

**Title:** Register framework: every register access recomputes field masks and calls into every field

`PeripheralRegister.ReadInner` and `WriteInner` are on the path of every access to a peripheral that defines its
registers with the register framework. In a profile of a guest that polls a UART status register (nRF52840 +
STM32H753 `uart_passthrough`, serial execution, 20 µs quantum, Linux arm64) the two methods were 17 % of all
samples, plus 3 % in `BitHelper.AssertMaskParameters` and `InvalidTagValues`, which they call. What they do per
access:

- For every field, `BitHelper` computes the mask from position and width again, several times, each time with
  range checks (`AssertMaskParameters`, not inlined); `ClearBits`/`SetBits` build the mask bit by bit in a loop.
- A read goes through all fields three times, a write twice, with a virtual call per field
  (`CallValueProviderHandler`, `CallReadHandler`, `CallWriteHandler`) that usually finds no callback.
- Every write goes through all tags to collect the allowed values (`InvalidTagValues`).
- The loops use the enumerator of `List<T>`.

## PR description

**Title:** Registers: Cheaper register reads and writes

Three commits, each measurable on its own:

1. **Iterate over an array of fields.** The fields only change while a register is defined; an array is kept next
   to the list and used by `ReadInner`/`WriteInner`.
2. **Compute the masks once.** Each field keeps its mask; the register keeps the mask of the fields that are not
   readable and whether any field is changed by reading (`ReadToClear`, `ReadToSet`), so the usual read needs no
   loop for that; the allowed values of tags are collected when a tag is defined. The write modes are the same
   operations as before, written with the field's mask.
3. **Don't call into fields without a callback.** The typed field tells its (untyped) base class whether a value
   provider, read or write callback is set; the register checks that flag instead of making a virtual call.

No behaviour changes: the order of callbacks, the values passed to them and the resulting register values are the
same.

A note for reviewers on commit 1: commit 2 alone (without the array) made the workload **4 % slower** although it
removes work. The JIT (.NET 10, arm64) then kept the `List<T>` enumerators of the remaining loops in memory
instead of registers. With arrays the code does not depend on that.

### Numbers

Apple M1, .NET 10, on the build with proposals 1–15, capacity (virtual seconds per wall second), mean ± sd, n=6,
builds interleaved (`perf-results/h1-master-registers.jsonl`):

| Workload | before | commit 1 | commits 1–2 | commits 1–3 |
|---|---|---|---|---|
| nRF52840 + STM32H753 UART hub, serial, 20 µs | 0.710 ± 0.014 | 0.786 ± 0.011 (+11 %) | 0.819 ± 0.029 (+15 %) | **0.858 ± 0.013 (+21 %)** |
| MPU-heavy Cortex-M (few peripheral accesses) | 6.176 ± 0.027 | 6.220 ± 0.029 | 6.202 ± 0.014 | 6.217 ± 0.043 |
| BLE pair, serial, 20 µs (bound by synchronisation) | 9.42 ± 0.09 | 9.42 ± 0.10 | 9.39 ± 0.08 | 9.40 ± 0.08 |
| HiFive Unleashed Linux, first 3 s | 0.689 ± 0.017 | 0.703 ± 0.025 | 0.684 ± 0.071 | 0.709 ± 0.010 |

Only the guest that spends its time in peripheral accesses gains; the others are within noise, as expected.
Linux arm64 (VM on the same M1, one run each, with profiling): 0.674 → 0.745 (+11 %); the two methods went from
17 % to 10 % of the samples.

x86-64: not measured yet (the host was not available); the change is plain C#, so I expect the same direction.

### Testing

All on the build with proposals 1–15 plus the three commits, Apple M1:

- **Guest-visible results bit-identical** to the build without them (UART output, executed instructions and PC of
  every CPU, SHA-256 of RAM at a fixed virtual time, fixed seed) for the 14 configurations listed in proposal 8.
- **Unit tests** (including `RegistersTests`, which cover every field mode): 635 tests, 629 pass, 6 skipped, as
  before.
- **Robot**, 180 suites (all of `tests/unit-tests`, all of `tests/peripherals`, and the STM32, nRF, Zedboard,
  ARMv8 and HiFive platform suites), 1 427 tests: 2 fail, both for reasons of this host, not of the change:
  `ST7789.Scroll Area Should Move On Scroll Start Address Increment` (needs `libgdiplus`, which is not installed)
  and `Zedboard.Should Ping Over Vmnet Helper` (needs a host helper; fails on pristine `master` too).
- Every commit builds on its own.
