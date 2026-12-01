# Proposal 9 (tlib, RISC-V): no TLB flush when SUM or MPP change

Branches: `dwzg/tlib` `topic/riscv-sum-tlb` (2 commits, based on `master` c9eea673, independent of the other
topics) and `dwzg/renode` `topic/riscv-sum-test` (the Robot test). The commit messages need the issue number.

Unlike proposal 8 this is independent of the host: it should help on x86-64 hosts as well (not measured, no host).

## Issue

**Title:** RISC-V: writing `sstatus.SUM` flushes the whole TLB — more than a million times while Linux boots

`csr_write_helper` flushes the TLB (and the jump cache) whenever a write to `mstatus`/`sstatus` changes MXR, MPP,
MPRV or SUM:

```c
if((val_to_write ^ mstatus) & (MSTATUS_MXR | MSTATUS_MPP | MSTATUS_MPRV | MSTATUS_SUM)) {
    tlb_flush(env, 1, true);
}
```

Linux sets SUM before every access to user memory and clears it afterwards (`__enable_user_access` /
`__disable_user_access`), so every `copy_from_user`, `copy_to_user`, `get_user`, `put_user`, ... flushes the TLB
twice. MPP changes on every MRET that returns to a lower privilege level than the trap came from, so every call
into machine mode firmware flushes it too.

Counted with a temporary build in the first 3 virtual seconds of `scripts/single-node/hifive_unleashed.resc`
(4 × U54 + E51, Linux): **1.25 million flushes**, of which 96 % because SUM changed, 2.5 % because only MPP changed
while MPRV was clear, 0.3 % because MPRV changed, and 1.0 % from `sfence.vma` (`satp`: 64 flushes). I counted the
flushes by cause, not the guest code that triggers them; the user-access helpers are my explanation for the SUM
changes. Each flush clears 64 KiB, and everything has to be translated again afterwards; `memset` called from
`tlb_flush` alone is 5–8 % of all samples in a profile.

## PR description

**Title:** riscv: Don't flush the TLB when SUM or MPP change

Two commits:

1. **MPP.** MPP only takes part in address translation (and in the PMP checks) as the privilege level of the data
   accesses of machine mode while MPRV is set. A write that changes MPP while MPRV is clear no longer flushes. A
   change of MPRV still does, so no entry created under MPRV survives.
2. **SUM.** The MMU modes are the privilege levels, and the mode of the reserved level 2 was unused
   (`riscv_set_mode` never selects it). It now is "supervisor mode with SUM set": `cpu_mmu_index` returns it when
   `priv == PRV_S` and SUM is set, and `get_physical_address` maps it back to supervisor privilege. The entries for
   the two states of the bit live side by side, and changing SUM selects the other set instead of invalidating
   anything. This is safe because translation blocks end after every CSR write and the MMU mode is part of their
   flags, so no block continues with the mode of the old state. Machine mode with MPRV set has one TLB for both
   states of SUM, so the flush is kept while MPRV is set. Nothing changes for privileged architectures before 1.10
   (they still flush).

MXR is left alone: it did not change once in the count above.

**Results** (upstream `master` with proposals 1–8 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd,
n=6):

| Workload | before | 1: MPP | 2: SUM |
|---|---|---|---|
| HiFive Unleashed Linux, first 3 s | 0.540 ± 0.032 | 0.553 ± 0.041 (within noise) | **0.701 ± 0.058 (1.30×)** |

Commit 1 removes 2.5 % of the flushes and is not measurable on its own. Other guests are not affected (Zedboard,
Cortex-A53, Cortex-M and Cortex-A9 workloads: the same within their noise). The HiFive workload is the noisiest
one I have (five harts in parallel execution); against pristine `master`, with all proposals, it goes from
0.294 ± 0.014 to 0.661 ± 0.055.

**Testing:**

- New `tests/unit-tests/riscv-sum.robot` (7 cases, RV64 with an Sv39 table that maps the same memory as a
  supervisor and as a user page): loads and stores to user memory from supervisor mode fault without SUM, work with
  it, **fault again after SUM is cleared although the address is in the TLB**, and work again after it is set
  again; the same for machine mode with MPRV when SUM or MPP change. The cases pass without the PR as well (the
  behaviour is unchanged). With two deliberate errors — no separate MMU mode but no flush either, and no flush
  while MPRV is set — the expected cases fail (2 each).
- First 3 s of HiFive Unleashed Linux bit-identical to the build without the PR (UART output, executed instructions
  and PC of all five harts, SHA-256 of RAM, serial execution, fixed seed).
- Robot: 1189 tests (`tests/unit-tests/*.robot`, including `tb_overwrite`, `memory-invalidation`, `mpu`, `pmp`,
  `riscv-sum`, and the NRF52840, STM32F4_Discovery, Zedboard, ARMv8M, ARMv8M-TrustZone,
  ARMv8A-Linux, ARMv8R, ARMv8R-PMSA, HiFive_Unleashed, STM32H7 and nucleo_h753zi platform suites) on the build with
  all proposals: 1187 passed, 1 skipped, 1 failed (`Zedboard.Should Ping Over Vmnet Helper`, which needs a host
  helper and fails without the changes as well).
- The RISC-V suites outside of that selection: `riscv-isa-tests-1..3`, `riscv-arch-tests-1..6`, and the platform
  suites `SiFive-FU540` (Linux), `Icicle-Kit` (Linux on four harts), `BeagleV-StarLight` (two Linux machines),
  `BeagleV-Fire` and `Fomu` (RV32 Linux): 31 of 31 pass.
