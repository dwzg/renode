# Proposal 11 (tlib): a leaner block preparation helper

Branch: `dwzg/tlib` `topic/block-preparation-helper` (1 commit, based on `master` c9eea673, independent of the other
topics). The commit message needs the issue number.

Host-independent (C code and three fewer TCG operations per block); measured on an arm64 host only.

## Issue

**Title:** `helper_prepare_block_for_execution` is up to 15 % of all samples for code with short blocks

Every translated block starts with a call of `helper_prepare_block_for_execution`, followed by a branch on its
result and by three more operations that load `tb->icount` and store it as the declared instructions count. In a
profile of a Cortex-A9 guest running branchy code (blocks of 1–3 instructions) the helper alone is 15.0 % of all
samples (about a third of what the CPU thread executes); 5.0 % for a Cortex-M4 workload, 2.7–3.4 % while Linux
boots on Zedboard, HiFive Unleashed and a 4 × Cortex-A53 platform.

The helper executes about 30 instructions on aarch64 in the common case, five of which are not about the block
at all: it sets up a stack frame only because one of its uncommon cases calls `tb_phys_invalidate`, and it loads
the `cpu` pointer through the GOT although the generated code has it in a register.

## PR description

**Title:** Make the block preparation helper leaner

- `env` is passed to the helper.
- The three uncommon cases (no instructions left, block longer than what is left, dirty block) move to a function
  of their own, so the helper is a leaf function on the common path.
- When no block-begin hook is registered, a second entry point of the same code,
  `helper_prepare_block_for_execution_and_declare`, also stores the declared instructions count, which the
  generated code did right after the call. With a hook the old sequence is kept (helper, hook, declaration).
- The flag the helper returns was a *local* temporary, which TCG writes to its frame at the end of the basic
  block; an ordinary one is enough.

The conditions, their order and the order of the state changes are the same as before.

**Results** (upstream `master` with proposals 1–10 applied, Apple M1, macOS, capacity = virtual/wall, mean ± sd,
n=6, builds interleaved):

| Workload | before | after | |
|---|---|---|---|
| Cortex-A9 compute loop, PMU off | 2.652 ± 0.008 | 3.108 ± 0.013 | **1.17×** |
| Cortex-A9 compute loop, PMU counting | 2.586 ± 0.007 | 3.072 ± 0.013 | **1.19×** |
| Cortex-M4, MPU reprogrammed on each context switch | 3.034 ± 0.013 | 3.262 ± 0.028 | 1.08× |
| Zedboard Linux, first 3 s | 0.845 ± 0.021 | 0.908 ± 0.008 | 1.07× |
| 4 × Cortex-A53 Linux, first 2 s | 0.487 ± 0.017 | 0.497 ± 0.019 | within noise |
| HiFive Unleashed Linux, first 3 s | 0.670 ± 0.049 | 0.651 ± 0.087 | within noise |

**What I tried first, and why it is not in the PR:** generating the common case inline as TCG operations (no call
at all). At steady state it is faster still (Cortex-A9 3.19 ± 0.04 against 3.07 ± 0.02 for this PR, n=3), but it
adds about 30 TCG operations and three basic blocks to every block, and **boots got slower** (Zedboard 0.817
against 0.911 for this PR, Cortex-A53 0.447 against 0.541), because that is paid for every block that is
translated. This PR has fewer operations per block than `master`.

**Testing:** see "Testing of proposals 11–13" in `PERFORMANCE.md` (bit-identical guest-visible results on the 14
configurations, Robot suites).
