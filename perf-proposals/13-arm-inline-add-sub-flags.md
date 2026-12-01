# Proposal 13 (tlib, Arm guests): flags of additions and subtractions without a helper call

Branches: `dwzg/tlib` `topic/arm-inline-add-sub-flags` (1 commit, based on `master` c9eea673, independent of the
other topics) and `dwzg/renode` `topic/arm-arithmetic-flags-test` (the Robot test). The commit messages need the
issue number.

Host-independent; measured on an arm64 host only. Affects 32-bit Arm guests (Arm and Thumb state, A/R/M profiles).

## Issue

**Title:** Arm: every flag-setting ADD/SUB/CMP/CMN calls a helper

`ADDS`, `SUBS`, `RSBS`, `CMP` and `CMN` are translated to calls of `helper_add_cc`/`helper_sub_cc`. The helpers
are a few instructions each, but a call makes TCG write back every guest register it holds in a host register and
load them again afterwards, and nearly every loop and every conditional branch has a `CMP` or `SUBS` in front of
it. In profiles the two helpers alone (without the calls and the reloads around them) are 5.8 % of all samples for
a Cortex-A9 compute loop, 4.4 % for a Cortex-M4 workload and 1.3 % while Linux boots on Zedboard.

## PR description

**Title:** arm: Compute the flags of additions and subtractions inline

`gen_add_CC`/`gen_sub_CC` generate the computation as TCG operations (the result, CF by an unsigned comparison,
VF with the expression the helpers used, NF and ZF as copies of the result) and replace the 18 calls of the two
helpers in `translate.c`; the helpers are removed. The values stored to `NF`, `ZF`, `CF` and `VF` are bit for bit
the ones the helpers stored. `ADC`/`SBC` keep their helpers.

**Results** (upstream `master` with proposals 1–12 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd,
n=6, builds interleaved):

| Workload | before | after | |
|---|---|---|---|
| Cortex-M4, MPU reprogrammed on each context switch (Thumb) | 3.313 ± 0.007 | 3.779 ± 0.023 | **1.14×** |
| Cortex-A9 compute loop, PMU off ¹ | 3.228 | 3.377 | 1.05× |
| Cortex-A9 compute loop, PMU counting ¹ | 3.168 | 3.318 | 1.05× |
| Zedboard Linux, first 3 s | 0.983 ± 0.023 | 0.978 ± 0.056 | no change |

¹ Medians of six runs: this workload has an occasional slow run with and without the PR (means: 3.234 ± 0.022 →
3.321 ± 0.149 and 3.082 ± 0.234 → 3.316 ± 0.017).

"before" is the build with proposals 1–12 and one more backend commit that I measured and dropped afterwards (it
made no measurable difference). The Linux boot does not gain: while code is translated all the time, ten TCG
operations instead of one call cost as much translation time as they save afterwards.

**Testing:**

- New `tests/unit-tests/arm-arithmetic-flags.robot`: `ADDS`, `CMN`, `SUBS`, `CMP` and `RSBS` on 12 operand pairs
  (zero, carry, signed overflow in both directions, borrow, equal operands), each with all four flags set and with
  all cleared beforehand, on a Cortex-A9 in Arm state and on a Cortex-M4 with the 16-bit and with the 32-bit Thumb
  encodings; the flags are read back with `MRS`. 360 checks. The test passes without the PR as well (the
  behaviour is unchanged); with two deliberate errors in the PR (CF of the subtraction inverted, VF of the addition
  computed with the expression of the subtraction) all three cases fail, each time on the first operand pair that tells the two apart.
- See "Testing of proposals 11–13" in `PERFORMANCE.md` for the rest (bit-identical guest-visible results, Robot
  suites).
