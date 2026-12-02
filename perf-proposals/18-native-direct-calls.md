# Proposal 18 (infrastructure): call tlib functions without three delegates in between

Branch: `dwzg/renode-infrastructure` `topic/native-direct-calls` (1 commit on `master` 55ef62e4e, independent of
the other topics). The commit message needs the issue number. Host-independent (C# only).

## Issue

**Title:** NativeBinder: every call to an imported native function goes through three delegates and a marshalling stub

A field marked `[Import]` (about 230 in `TranslationCPU` and the architecture classes) is bound by `NativeBinder`
like this:

1. `Marshal.GetDelegateForFunctionPointer` creates a delegate of a generated type, with its marshalling stub;
2. `Delegate.CreateDelegate` wraps the `Invoke` method of that delegate in a delegate of the field's type;
3. for imports with the exception wrapper (all but three), a dynamic method loads delegate 2 from a field, calls
   it and then calls `ExceptionKeeper.ThrowExceptions`; a delegate bound to that method goes into the field.

So `TlibExecute(n)` is delegate → dynamic method → delegate → delegate → marshalling stub → `tlib_execute_ex`.
With small quanta this path runs several times per quantum and machine (`TlibExecute`,
`TlibGetExecutedInstructions`, interrupt lines, …). In a profile of two nRF52840 machines with a 20 µs quantum
(serial execution on the time source thread) `SinglecastDelegateInvokeStub`, the marshalling stub and
`JIT_InitPInvokeFrame` together were 8–10 % of the samples of the thread.

## PR description

**Title:** NativeBinder: Call imports that need no marshalling directly

For imports whose parameters and return value are integers or pointers (`int`, `uint`, `long`, `ulong`, `IntPtr`
and the smaller integer types; all but about 15 of them), `NativeBinder` now emits one dynamic method per import:

```
ldarg 1 … ldarg n
ldc.i8 <address of the native function>; conv.i
calli unmanaged cdecl <signature>
[ldarg.0; ldfld ExceptionKeeper; call ThrowExceptions]     // as before, when the import uses the wrapper
ret
```

and binds the field's delegate to it. One delegate invocation is left, and the JIT compiles the `calli` to an
inline native call, because nothing has to be marshalled.

Imports with `bool`, `string` or enum parameters (none on a hot path) are bound as before, so their
marshalling does not change. The exception handling does not change either: the native `_ex` wrapper is still
the function that is called, and `ThrowExceptions` runs after it as before.

### Numbers

Apple M1, .NET 10, on the build with proposals 1–17, capacity (virtual seconds per wall second), mean ± sd, n=6,
builds interleaved (`perf-results/h1-master-native-calls.jsonl`):

| Workload | before | with direct calls |
|---|---|---|
| BLE pair (2 × nRF52840), serial, 20 µs | 9.42 ± 0.08 | **9.69 ± 0.07 (+2.8 %)** |
| BLE pair, serial, 10 µs | 5.00 ± 0.02 | **5.16 ± 0.02 (+3.2 %)** |
| nRF52840 + STM32H753 UART hub, serial, 20 µs | 0.896 ± 0.030 | 0.903 ± 0.017 |
| MPU-heavy Cortex-M | 6.280 ± 0.050 | 6.282 ± 0.045 |

So: about 3 % where the time goes into synchronisation (many short calls into tlib), nothing where it goes into
guest code or peripheral accesses (those are calls from tlib into C#, which this does not touch).

Tried together with it and **dropped**: `ExceptionKeeper.ThrowExceptions` reads a `ThreadLocal` and calls LINQ
`Any()` after every native call; a counter that avoids both made no measurable difference (the column `keeper`
in the results file: 9.64 ± 0.11 and 5.18 ± 0.04).

x86-64 and Linux: not measured yet. (The Linux VM on the M1 is too noisy for this workload: sd 5–8 %.)

### Testing

On the build with proposals 1–17 plus this commit, Apple M1:

- **Guest-visible results bit-identical** to the build without it for the 14 configurations of proposal 8.
- **Robot**, the 181 suites of proposal 17 (all of `tests/unit-tests` and `tests/peripherals`, the STM32, nRF,
  Zedboard, ARMv8 and HiFive platform suites), 1 429 tests: the 2 failures that belong to the host
  (`libgdiplus`, vmnet helper), and 2 more in this run (`AD4011.Should Read Correct Voltage`,
  `AndesATCPIT100.PIT Should Fire Interrupts Correctly In 32-bit Mode`) with
  `FileExistsError: … robot-calli/logs` in their setup: two parallel jobs of the test runner created the results
  directory at the same time. Both suites pass when run again.
- The suites that make managed code throw through tlib (CPU aborts, bus faults, external MMU) are part of
  `tests/unit-tests`.
