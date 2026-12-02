# Proposal 15 (tlib, bug fix, x86-64 hosts): 8-byte accesses skip the PMP/MPU check on partly protected pages

Branches: `dwzg/tlib` `topic/tlb-one-shot-flag` (1 commit, based on `master` c9eea673, independent of the other
topics) and `dwzg/renode` `topic/partial-page-protection-test` (the Robot tests). The commit messages need the
issue number.

This is not a performance change. It came out of the work on the aarch64 backend (proposal 8), where my first
inline TLB lookup had the same flaw and a host-side test caught it; it could only be shown on x86-64 once a real
x86-64 host was available (2026-12-02).

**Status: the bug is demonstrated on a real x86-64 host (Ryzen 9 5950X) with pristine `master`. The fix is
verified with the i386 backend in an x86-64 Linux machine under Rosetta (the real host was down), and on an arm64
host with the inline TLB lookup of proposal 8. A run of the fix on real x86-64 hardware would be the last
confirmation; nothing in the result depends on timing.**

## Issue

**Title:** x86-64 hosts: 8-byte accesses at addresses ≡ 4 (mod 8) bypass PMP/MPU checks and alignment traps on
pages with a region boundary

A page that a PMP or MPU region covers only partly gets a TLB entry with `TLB_ONE_SHOT` set
(`tlb_set_page`, `size < TARGET_PAGE_SIZE`), so that every access to the page takes the slow path and is checked
again. `TLB_ONE_SHOT` is bit 2 of the entry (`include/cpu-all.h`).

The inline TLB lookup of the i386 backend (`tcg_out_tlb_load`, `tcg/i386/tcg-target.c`) masks the address with

```c
TARGET_PAGE_MASK | ((1 << s_bits) - 1)
```

and compares the result with the entry. Keeping the low bits makes unaligned accesses miss, because the low bits
of a normal entry are zero. For an 8-byte access (`s_bits == 3`) the mask keeps bits 2..0. An address with
`addr & 7 == 4` therefore **equals a one-shot entry of its page**, and the access goes to memory directly: no
`tlb_fill`, no PMP/MPU check, no alignment check. (The comment at `CPUTLBEntry` in `include/cpu-defs.h` still says
bits 2..0 of an entry are zero.)

What a guest needs: an 8-byte load or store whose address is 4 modulo 8, to a page with a one-shot entry that some
earlier access created. That is:

- **Cortex-M with an MPU:** `vldr`/`vstr`/`vpush`/`vpop` of double-precision registers only need 4-byte alignment,
  so 4 modulo 8 is a normal address for them. A small no-access region inside a page, such as a stack guard, is
  not enforced for these instructions.
- **RISC-V with PMP:** unaligned `ld`/`sd` (and `fld`/`fsd`). They neither fault on memory that PMP denies nor
  raise the address-misaligned exception that Renode raises for them otherwise.
- Any other guest with 64-bit accesses and sub-page protection.

Hosts with the aarch64 backend are not affected on `master` (no inline lookup there).

**Reproduction** (tests in `dwzg/renode`, `topic/partial-page-protection-test`): on pristine `master` (renode
71b928b3, tlib c9eea673), x86-64 Linux host (Ryzen 9 5950X), `tests/unit-tests/riscv-pmp-partial-page.robot`:

| Case | arm64 host | x86-64 host |
|---|---|---|
| 8-byte load from the accessible part | no trap (correct) | no trap (correct) |
| 4-byte load from the inaccessible part, at +4 | load access fault | load access fault |
| aligned 8-byte load from the inaccessible part | load access fault | load access fault |
| unaligned 8-byte load from the inaccessible part, at +4 | load access fault | **no trap** |
| unaligned 8-byte store to the inaccessible part, at +4 | store access fault | **no trap** |
| unaligned 8-byte load from the accessible part, at +4 | load address misaligned | **no trap** |
| unaligned 8-byte store to the accessible part, at +4 | store address misaligned | **no trap** |

The Cortex-M case in `mpu.robot` (`8-Byte Access To A Small Region Inside A Page Should Fault`) passes on arm64 and
fails on pristine `master` with the i386 backend (x86-64 Linux under Rosetta), together with the same four RISC-V
cases.

## PR description

**Title:** tlb: Move TLB_ONE_SHOT out of the bits used by the alignment check

`TLB_ONE_SHOT` moves from bit 2 to bit 7. No flag uses bit 7 (bits 3 to 5 are `TLB_INVALID_MASK`, `TLB_NOTDIRTY`
and `TLB_MMIO`, bit 6 is `IO_MEM_EXECUTABLE_IO`), and it is below the smallest page size (10 bits). An address
masked for the inline comparison can never have it set, so a one-shot entry never matches inline, for any access
size and in any backend.

One place relied on the flag being below `IO_MEM_ROM`: `get_page_addr_code` compares the low bits of the code
entry with `IO_MEM_ROM` to detect code outside of RAM and ROM. It masks the flag out now. (Without that,
single-stepping in a page with a region boundary reports a code fetch abort; `mpu.robot` and `hifive1-pmp.robot`
catch it.)

I preferred this over a change in the backend: testing the bit in generated code would cost an instruction in every
8-byte access (most accesses of 64-bit guests), while this costs nothing and also covers backends that get an
inline lookup later (proposal 8 does it for aarch64 and has to treat bit 2 specially because of this).

The generated code does not change, only the value of a constant used in C, so there is nothing to measure.

### Testing

- New: `tests/unit-tests/riscv-pmp-partial-page.robot` (7 cases, see the table) and one case in
  `tests/unit-tests/mpu.robot`.
- arm64 host (Apple M1), on the build with all other proposals including the inline TLB lookup for aarch64:
  the new tests and `pmp`, `mpu`, `hifive1-pmp`, `et171-pmp`, `riscv-external-pmp`, `arm-domain-access-control`:
  36 of 36 pass. Guest-visible results bit-identical to the same build without the change for the 14
  configurations of proposal 8, with the default translation cache and with 128 MiB (28 of 28).
- The host-side emitter test of proposal 8 covers entries with bit 6 and bit 7 set in addition to bits 2 to 5:
  291 708 checks, 0 failed.
- i386 backend (x86-64 Linux under Rosetta), `master` against `master` with the change: the new tests and `mpu`,
  `pmp`, `hifive1-pmp`, `et171-pmp`, `riscv-external-pmp`: 28 of 33 pass without the change (the five cases
  above fail), 33 of 33 with it. Guest-visible results bit-identical for the 14 configurations, with both
  translation cache sizes (28 of 28).
