# Proposal 14 (tlib, Arm guests): no TLB flush when the domain access control register alternates between two values

Branches: `dwzg/tlib` `topic/arm-domain-access-tlb` (1 commit, based on `master` c9eea673, independent of the other
topics) and `dwzg/renode` `topic/arm-domain-access-test` (the Robot test). The commit messages need the issue
number.

Host-independent; measured on an arm64 host only. Affects 32-bit Arm A-profile guests that use domains, i.e. every
ARMv7 Linux without LPAE (`CONFIG_CPU_SW_DOMAIN_PAN`, on by default there). This is the Arm counterpart of
proposal 9 (RISC-V `SUM`).

## Issue

**Title:** Arm: every write to the DACR flushes the whole TLB — 94 000 times per second while Linux runs on Zedboard

`set_c3` (`arch/arm/system_registers.c`) flushes the TLB and the jump cache on every write to the domain access
control register:

```c
env->cp15.c3 = val;
tlb_flush(env, 1, true); /* Flush TLB as domain not tracked in TLB */
```

Linux for ARMv7 without LPAE implements "privileged access never" with domains: the user domain is switched off on
every entry to the kernel, switched on again when it returns to user space, and switched on and off around every
access to user memory (`uaccess_save_and_enable`/`uaccess_restore`). Each of these is a DACR write.

Counted with a temporary build on `scripts/single-node/zedboard.resc` (Cortex-A9, Linux): **543 975 TLB flushes in
the first 8 virtual seconds, 543 193 of them (99.9 %) from DACR writes**; 605 from context ID changes, 104 from
`TLBIASID`, 2 from `TLBIALL`. 19 496 of the DACR writes (3.6 %) write the value the register already has. In the
first 3 seconds, where the kernel is still starting, it is 74 801 flushes (74 194 from the DACR); after that about
94 000 per virtual second. Every flush is followed by page table walks and slow-path block lookups for whatever
runs next: in those first 3 seconds 6.7 million of 26 million lookups of the next block miss the jump cache (it is
cleared by the flush) and take the slow path through the hash table; `cpu_exec`, which contains it, is 6.8 % of
all samples in a profile.

## PR description

**Title:** arm: Don't flush the TLB when the domain access control register alternates between two values

An entry depends on the DACR only through the two bits of the domain of its page, and guests alternate between a
few values. The PR keeps **two sets of TLB entries**, one for the current value of the register and one for the
value it had before:

- writing the current value does nothing;
- writing the value of the other set switches the sets, without any flush;
- any other value takes over the set that is not in use, which is flushed first (with the jump cache).

The sets are MMU modes: `MMUMode` gets a third bit next to `user` and `secure`, and `NB_MMU_MODES` goes from 4 to 8
for A/R-profile cores (M-profile cores have no DACR and keep 4). The MMU index is a constant in generated code, so
the set is also a flag of translation blocks (`ARM_TBFLAG_DACR_SET`); blocks already end after a write to the
register. All other flushes cover every mode, i.e. both sets, as before, so the set that is not in use never has
an entry that a later change of the page tables, the ASID or anything else should have removed.

One more line of defence: `cpu_handle_mmu_fault` refuses to add an entry to the set that is not in use. Guest code
cannot ask for that, but `virt_to_phys` (address translation for the monitor and for GDB) tries every MMU mode when
the current one has no mapping, and an entry created that way would belong to the wrong value of the register.

Cost: the CPU state grows by 36 KiB (four more modes of 256 entries), and a full flush clears 64 KiB of TLB instead
of 32. I have no workload that flushes often for other reasons on an A/R-profile core to measure the latter (the
MPU workload is a Cortex-M4, which is not affected).

**Results** (upstream `master` with proposals 1–13 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd,
n=6, builds interleaved):

| Workload | before | after | |
|---|---|---|---|
| Zedboard Linux, first 3 s (kernel starting) | 0.999 ± 0.030 | 1.074 ± 0.023 | 1.08× |
| Zedboard Linux, seconds 4 to 8 (user space) | 3.038 ± 0.020 | 3.528 ± 0.056 | **1.16×** |
| the same with CPUs executed on the time source thread (proposal 2) | 3.719 ± 0.027 | 4.597 ± 0.138 | **1.24×** |
| Cortex-A9 compute loop without MMU | 3.382 ± 0.012 | 3.392 ± 0.012 | no change |
| Cortex-M4 MPU workload (not affected: M-profile) | 3.791 ± 0.020 | 3.794 ± 0.017 | no change |

Upper bound for comparison, a build that never flushes on DACR writes (incorrect, but Linux boots): 1.057 ± 0.049
and 3.541 ± 0.047 (n=3) for the first two rows, so nothing is left on the table.

**Testing:**

- New `tests/unit-tests/arm-domain-access-control.robot` (4 cases; Cortex-A9 with two sections in a domain of
  their own, one of them read-only): loads and stores work while the domain is "client", **fault after the domain
  was switched to "no access" although the address is in the TLB**, and work again after it was switched back;
  the same for the permissions of a read-only section when the domain alternates between "manager" and "client";
  three values in rotation, which exercises the take-over of a set; and repeated writes of the same value. The
  cases pass without the PR as well (the behaviour is unchanged). With two deliberate errors they fail: no flush
  and no switch at all (all 4 cases), and switching the sets without checking which value the other set holds
  (the case with three values).
- First 3 s of Zedboard Linux and the 13 other configurations of proposal 8 bit-identical to the build without
  the PR (UART output, executed instructions and PC, SHA-256 of RAM, fixed seed), with the default translation
  cache and with one of 128 MiB.
- Robot: 118 files, 1196 tests (`tests/unit-tests/*.robot` and the platform suites listed in proposal 8, among
  them `Zedboard` with its Linux boots): 1194 pass, 1 skipped, 1 failed (`Zedboard.Should Ping Over Vmnet Helper`,
  which needs a host helper and fails without the changes as well). Further suites that use A/R-profile cores:
  `zynqmp`, `zynqmp_linux` (Cortex-R5 next to Cortex-A53), `ARM_Cortex-R8`, `arm-signals-unit`: all pass (the
  first test of `ARM_Cortex-R8` only when the suite is run alone, after the harness race at parallel start-up).
- The commit builds on its own on `master` without warnings; tlib also compiles for an x86-64 host with it.
