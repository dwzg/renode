#!/usr/bin/env python3
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
"""Critical-path view of a `perf record -g` profile of Renode.

Reads `perf script` output (stdin or a file), drops samples whose stack shows the thread
waiting (spinning or blocked), and prints per thread:
  - active/wait split,
  - top self symbols of active samples,
  - top inclusive (any frame on the stack) symbols of active samples.

Run perf with DOTNET_PerfMapEnabled=1 and DOTNET_EnableWriteXorExecute=0 so JIT frames resolve.

  perf script -i perf.data -F comm,tid,ip,sym,dso | perf_critical.py --top 40
"""

import argparse
import collections
import re
import sys

WAIT_PATTERNS = [
    r"SpinWait", r"sched_yield", r"futex", r"__lll_lock_wait", r"pthread_cond_(timed)?wait",
    r"SemaphoreSlim::Wait", r"SemaphoreSlim\.Wait", r"MonitorCondition\.Wait", r"MonitorCondition::Wait",
    r"Monitor\.Wait", r"ObjectNative::WaitTimeout", r"WaitHandle\.Wait", r"\bdo_idle\b", r"cpu_idle",
    r"LowLevelLifoSemaphore", r"Thread\.Sleep", r"nanosleep", r"epoll_wait", r"Socket.*Receive", r"__select",
    r"poll\b",
]
WAIT = re.compile("|".join(WAIT_PATTERNS))


def parse(stream):
    """Yield (comm, frames) with frames leaf-first."""
    comm = None
    frames = []
    for line in stream:
        line = line.rstrip("\n")
        if not line.strip():
            if comm is not None:
                yield comm, frames
            comm, frames = None, []
            continue
        if not line.startswith((" ", "\t")):
            # header: "<comm> <tid> ..." - comm may contain spaces; tid is the first all-digit field
            parts = line.split()
            idx = next((i for i, p in enumerate(parts) if p.isdigit()), len(parts))
            comm = " ".join(parts[:idx]) or "?"
            continue
        m = re.match(r"\s*([0-9a-f]+)\s+(.*?)\s+\((.*)\)\s*$", line)
        if m:
            sym = m.group(2)
            dso = m.group(3).split("/")[-1]
            if sym == "[unknown]":
                sym = f"[{dso}]"
            sym = re.sub(r"\[OptimizedTier1\]|\[Optimized\]|\[Tier0\]|\[Tier1\]|\[QuickJitted\]|\[Instrumented.*?\]|\[PreJIT\]", "", sym).strip()
            frames.append(sym)
    if comm is not None:
        yield comm, frames


def parse_speedscope(path, quantum_ms=0.1):
    """Yield (thread name, frames leaf-first) from a speedscope file (e.g. `dotnet-trace convert --format speedscope`).

    'evented' profiles are turned into pseudo-samples: every `quantum_ms` of time spent in a stack counts as one sample.
    """
    import json
    data = json.load(open(path))
    names = [f["name"] for f in data["shared"]["frames"]]
    for prof in data["profiles"]:
        thread = prof.get("name", "?")
        if prof.get("type") == "sampled":
            for stack in prof["samples"]:
                yield thread, [names[i] for i in reversed(stack)]
            continue
        stack, last, acc = [], None, collections.defaultdict(float)
        for ev in prof.get("events", []):
            if last is not None and stack:
                acc[tuple(stack)] += ev["at"] - last
            last = ev["at"]
            if ev["type"] == "O":
                stack.append(ev["frame"])
            elif stack:
                stack.pop()
        for st, ms in acc.items():
            frames = [names[i] for i in reversed(st)]
            for _ in range(int(round(ms / quantum_ms))):
                yield thread, frames


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("file", nargs="?", default="-")
    p.add_argument("--top", type=int, default=30)
    p.add_argument("--thread", action="append", help="only threads whose name starts with this (repeatable)")
    p.add_argument("--merge-threads", action="store_true", help="aggregate active samples of all threads")
    args = p.parse_args()

    if args.file.endswith(".json"):
        samples = parse_speedscope(args.file)
    else:
        samples = parse(sys.stdin if args.file == "-" else open(args.file))
    total = collections.Counter()
    wait = collections.Counter()
    self_c = collections.defaultdict(collections.Counter)
    incl_c = collections.defaultdict(collections.Counter)
    for comm, frames in samples:
        if args.thread and not any(comm.startswith(t) for t in args.thread):
            continue
        key = "all" if args.merge_threads else comm
        total[key] += 1
        if any(WAIT.search(f) for f in frames):
            wait[key] += 1
            continue
        if frames:
            self_c[key][frames[0]] += 1
            for f in set(frames):
                incl_c[key][f] += 1

    grand = sum(total.values())
    for key, n in total.most_common():
        active = n - wait[key]
        print(f"\n=== {key}: {n} samples ({100 * n / grand:.1f}% of all), active {active} ({100 * active / max(n, 1):.1f}%), waiting {wait[key]}")
        if not active:
            continue
        print(f"  -- self (active), % of this thread's active samples")
        for sym, c in self_c[key].most_common(args.top):
            print(f"  {100 * c / active:6.2f}%  {sym}")
        print(f"  -- inclusive (active)")
        for sym, c in incl_c[key].most_common(args.top):
            print(f"  {100 * c / active:6.2f}%  {sym}")


if __name__ == "__main__":
    sys.exit(main())
