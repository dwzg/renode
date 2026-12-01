#!/usr/bin/env python3
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
"""Benchmark Renode builds on a workload, driving the monitor over its socket.

Each run starts a fresh Renode, loads the workload, runs a warm-up and then a
measured interval, and reports capacity = virtual time / wall time.

Two measurement modes:
  runfor  - `emulation RunFor <measure>`; capacity = measure / wall time of the
            command. Every run executes exactly the same virtual work.
  sample  - `start`, read `machine ElapsedVirtualTime` twice, `window` wall
            seconds apart; capacity = delta virtual / delta wall.

Builds are interleaved (A B A B ...) so slow drift of the host (thermal,
background load) spreads evenly over all builds.

Example:
  renode_bench.py --build base=~/renode-base --build new=~/renode \\
      --workload tools/perf/workloads/w1_two_nrf52.resc --reps 5 \\
      --warmup 0.5 --measure 2 --json results.jsonl
"""

import argparse
import json
import os
import re
import select
import signal
import socket
import statistics
import subprocess
import sys
import tempfile
import time

ANSI = re.compile(rb"\x1b\[[0-9;?]*[A-Za-z]")
TELNET = re.compile(rb"\xff[\xfb-\xfe].|\xff[\xf0-\xfa]")
PROMPT = re.compile(r"\(([^()\n]+)\) $")


class Monitor:
    def __init__(self, port, timeout=120):
        deadline = time.time() + timeout
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", port), timeout=5)
                break
            except OSError:
                if time.time() > deadline:
                    raise
                time.sleep(0.2)
        self.buf = b""
        self.read_until_prompt(timeout)

    def read_until_prompt(self, timeout):
        return self.read_until(lambda text: PROMPT.search(text), timeout)

    def read_until(self, done, timeout):
        deadline = time.time() + timeout
        while True:
            text = self._clean(self.buf)
            if done(text):
                self.buf = b""
                return text
            remaining = deadline - time.time()
            if remaining <= 0:
                raise TimeoutError("no monitor prompt; got: " + text[-500:])
            r, _, _ = select.select([self.sock], [], [], min(remaining, 1.0))
            if r:
                chunk = self.sock.recv(65536)
                if not chunk:
                    raise ConnectionError("monitor closed; got: " + text[-500:])
                self.buf += chunk

    def cmd(self, command, timeout=600):
        # The monitor can print a prompt more than once (e.g. after a long `RunFor`), so the end of the
        # output is marked with an `echo` of a unique sentinel sent right after the command.
        self.seq = getattr(self, "seq", 0) + 1
        marker = f"@@renode-bench-{self.seq}@@"
        sentinel = f'echo "{marker}"'
        self.sock.sendall(command.encode() + b"\n" + sentinel.encode() + b"\n")
        marker_line = re.compile(r"^" + re.escape(marker) + r"\s*$", re.M)

        def done(text):
            m = marker_line.search(text)
            return m is not None and PROMPT.search(text[m.end():])

        out = self.read_until(done, timeout)
        out = out[:out.rfind(sentinel)] if sentinel in out else out
        # drop the echoed command and prompt-only lines
        lines = [l for l in out.splitlines() if l.strip() and not PROMPT.fullmatch(l.strip() + " ")]
        lines = [l for l in lines if not l.strip().endswith(command.strip())]
        body = "\n".join(lines).strip()
        if "There was an error" in body or body.startswith("Could not"):
            raise RuntimeError(f"monitor command failed: {command!r}: {body}")
        return body

    def close(self):
        try:
            self.sock.sendall(b"quit\n")
        except OSError:
            pass
        self.sock.close()

    @staticmethod
    def _clean(data):
        data = TELNET.sub(b"", ANSI.sub(b"", data))
        return data.decode(errors="replace").replace("\r", "")


def parse_time(text):
    """Parse a monitor-printed time interval, e.g. '00:00:01.234567' or a TimeStamp."""
    m = re.search(r"(\d+):(\d\d):(\d\d)\.(\d+)", text)
    if not m:
        raise ValueError("cannot parse time: " + text)
    h, mi, s, frac = m.groups()
    return int(h) * 3600 + int(mi) * 60 + int(s) + int(frac) / 10 ** len(frac)


RUNTIME_STATS = ('python "import System; print System.GC.GetTotalAllocatedBytes(True), '
                 'System.GC.CollectionCount(0), System.Threading.Monitor.LockContentionCount"')


def runtime_stats_delta(pair):
    a, b = ([int(x) for x in s.split()[-3:]] for s in pair)
    return {"alloc_bytes": b[0] - a[0], "gen0": b[1] - a[1], "lock_contentions": b[2] - a[2]}


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def emulator_pid(pid):
    """The 'renode' launcher may be a script that starts dotnet as a child; return the deepest descendant."""
    while True:
        try:
            children = subprocess.run(["pgrep", "-P", str(pid)], capture_output=True, text=True).stdout.split()
        except FileNotFoundError:
            return pid
        if not children:
            return pid
        pid = int(children[-1])


def run_once(build, args, env_extra, post_extra=()):
    port = free_port()
    log = tempfile.NamedTemporaryFile(prefix="renode-bench-", suffix=".log", delete=False)
    env = dict(os.environ)
    env.update(env_extra)
    cmdline = args.wrap.split() + [os.path.join(build, "renode"), "--disable-gui", "--plain", "-P", str(port)]
    # extra Renode options, e.g. "--config FILE" to change the translation cache size
    cmdline += os.environ.get("RENODE_BENCH_EXTRA_ARGS", "").split()
    proc = subprocess.Popen(cmdline, cwd=build, stdout=log, stderr=subprocess.STDOUT,
                            stdin=subprocess.DEVNULL, env=env)
    mon = None
    try:
        mon = Monitor(port)
        for c in args.pre:
            mon.cmd(c)
        mon.cmd(f"include @{os.path.abspath(args.workload)}", timeout=600)
        for c in list(args.post) + list(post_extra):
            mon.cmd(c)
        mon.cmd("emulation SetAdvanceImmediately true")
        warmup_start = time.perf_counter()
        warmed_up = 0.0
        if args.warmup > 0:
            mon.cmd(f'emulation RunFor "{args.warmup}"', timeout=3600)
            warmed_up = args.warmup
        # Fast configurations finish the virtual warm-up before the JIT has settled (tiered compilation needs
        # wall time), so optionally keep warming up, in steps of the warm-up interval, for a minimum wall time.
        while args.warmup > 0 and time.perf_counter() - warmup_start < args.min_warmup_wall:
            mon.cmd(f'emulation RunFor "{args.warmup}"', timeout=3600)
            warmed_up += args.warmup
        result = {}
        profiler = None
        if args.profile_cmd:
            out = f"{args.profile_out}-{os.path.basename(build.rstrip('/'))}-{int(time.time())}"
            pc = args.profile_cmd.format(pid=emulator_pid(proc.pid), out=out)
            profiler = subprocess.Popen(pc, shell=True, start_new_session=True)
            time.sleep(args.profile_delay)
            result["profile"] = out
        before = {c: mon.cmd(c) for c in args.around}
        if args.mode == "runfor":
            t0 = time.perf_counter()
            mon.cmd(f'emulation RunFor "{args.measure}"', timeout=3600)
            wall = time.perf_counter() - t0
            if profiler:
                try:
                    os.killpg(profiler.pid, signal.SIGINT)
                except (ProcessLookupError, PermissionError):
                    pass  # the profiler has already exited
                profiler.wait()
            result.update(virtual=args.measure, wall=wall, capacity=args.measure / wall, warmed_up=warmed_up)
        else:
            mon.cmd("start")
            time.sleep(1.0)
            v0 = parse_time(mon.cmd("machine ElapsedVirtualTime"))
            t0 = time.perf_counter()
            time.sleep(args.window)
            v1 = parse_time(mon.cmd("machine ElapsedVirtualTime"))
            wall = time.perf_counter() - t0
            mon.cmd("pause")
            result.update(virtual=v1 - v0, wall=wall, capacity=(v1 - v0) / wall)
        for c in args.around:
            result.setdefault("around", {})[c] = [before[c], mon.cmd(c)]
        for c in args.after:
            result.setdefault("after", {})[c] = mon.cmd(c)
        return result
    finally:
        if mon:
            mon.close()
        try:
            proc.wait(timeout=20)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        log.close()
        if not args.keep_logs:
            os.unlink(log.name)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--build", action="append", required=True, metavar="NAME=DIR",
                   help="Renode checkout/package containing the 'renode' launcher (repeatable)")
    p.add_argument("--workload", required=True, help=".resc file to include")
    p.add_argument("--reps", type=int, default=3)
    p.add_argument("--mode", choices=["runfor", "sample"], default="runfor")
    p.add_argument("--warmup", type=float, default=0.5, help="virtual seconds before measuring")
    p.add_argument("--min-warmup-wall", type=float, default=0.0,
                   help="keep warming up (in steps of --warmup) until this many wall seconds have passed")
    p.add_argument("--measure", type=float, default=2.0, help="virtual seconds measured (runfor)")
    p.add_argument("--window", type=float, default=20.0, help="wall seconds sampled (sample)")
    p.add_argument("--pre", action="append", default=[], help="monitor command before the workload")
    p.add_argument("--post", action="append", default=[], help="monitor command after the workload")
    p.add_argument("--post-build", action="append", default=[], metavar="NAME:CMD",
                   help="monitor command after the workload, for one build only (repeatable)")
    p.add_argument("--after", action="append", default=[], help="monitor command whose output is recorded after measuring")
    p.add_argument("--around", action="append", default=[], help="monitor command recorded right before and after measuring")
    p.add_argument("--runtime-stats", action="store_true",
                   help="record allocated bytes, gen0 GCs and lock contentions around the measured interval")
    p.add_argument("--env", action="append", default=[], metavar="NAME:K=V", help="environment for one build")
    p.add_argument("--wrap", default="", help="command prefix for Renode, e.g. 'taskset -c 2-3'")
    p.add_argument("--profile-cmd", help="shell command started for the measured interval and stopped with SIGINT; "
                   "{pid} is the emulator process, {out} an output path prefix")
    p.add_argument("--profile-out", default="profile", help="output prefix for --profile-cmd")
    p.add_argument("--profile-delay", type=float, default=1.0, help="seconds to let the profiler attach")
    p.add_argument("--label", default="", help="free-form label stored with the results")
    p.add_argument("--json", help="append results as JSON lines to this file")
    p.add_argument("--keep-logs", action="store_true")
    args = p.parse_args()

    if args.runtime_stats:
        args.around.append(RUNTIME_STATS)
    builds = dict(b.split("=", 1) for b in args.build)
    envs = {name: {} for name in builds}
    for e in args.env:
        name, kv = e.split(":", 1)
        k, v = kv.split("=", 1)
        envs[name][k] = v

    posts = {name: [] for name in builds}
    for e in args.post_build:
        name, c = e.split(":", 1)
        posts[name].append(c)

    results = {name: [] for name in builds}
    for rep in range(args.reps):
        order = list(builds) if rep % 2 == 0 else list(reversed(builds))
        for name in order:
            r = run_once(os.path.abspath(os.path.expanduser(builds[name])), args, envs[name], posts[name])
            r.update(build=name, rep=rep, wrap=args.wrap, post_build=posts[name], workload=os.path.basename(args.workload), mode=args.mode,
                     label=args.label, time=time.strftime("%Y-%m-%dT%H:%M:%S"))
            if RUNTIME_STATS in r.get("around", {}):
                r["runtime"] = runtime_stats_delta(r["around"][RUNTIME_STATS])
            results[name].append(r)
            extra = ""
            if "runtime" in r:
                rt = r["runtime"]
                extra = f"  alloc {rt['alloc_bytes'] / r['virtual'] / 1e6:.1f} MB/vs, gen0 {rt['gen0']}, contentions {rt['lock_contentions']}"
            print(f"[{rep}] {name:>12}: capacity {r['capacity']:.4f}  (virtual {r['virtual']:.3f} s in {r['wall']:.2f} s){extra}",
                  flush=True)
            if args.json:
                with open(args.json, "a") as f:
                    f.write(json.dumps(r) + "\n")

    print()
    base = None
    for name, rs in results.items():
        caps = [r["capacity"] for r in rs]
        mean = statistics.mean(caps)
        sd = statistics.stdev(caps) if len(caps) > 1 else 0.0
        rel = ""
        if base is None:
            base = mean
        else:
            rel = f"  x{mean / base:.3f} vs first"
        print(f"{name:>12}: capacity {mean:.4f} ± {sd:.4f} (sd, n={len(caps)}, min {min(caps):.4f}, max {max(caps):.4f}){rel}")


if __name__ == "__main__":
    sys.exit(main())
