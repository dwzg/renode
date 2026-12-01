#!/usr/bin/env python3
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
"""Check that builds/settings produce identical guest-visible results.

Runs a workload for a fixed virtual time with each build (and optional extra monitor commands
per build), then records for every machine:
  - the UART output (file backends on the given UARTs),
  - executed instructions and PC of every CPU,
  - SHA-256 of a memory range,
and compares the records of all runs. Exit code 0 if all are identical.

  determinism.py --build base=DIR --build new=DIR --post-build 'new:emulation Set...' \\
      --workload tools/perf/workloads/w1_ble_pair.resc --time 5 --uart uart0 \\
      --memory 0x20000000:0x40000 --post 'emulation SetGlobalSerialExecution true'
"""

import argparse
import hashlib
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import renode_bench  # noqa: E402

STATE = ('python "import clr; clr.AddReference(\'System.Security.Cryptography\'); from System.Security.Cryptography import SHA256; from System import BitConverter; '
         'ms = emulationManager.Instance.CurrentEmulation.Machines; '
         "print '|'.join([m.ToString() + ':' + ','.join([str(c.ExecutedInstructions) + '@' + str(c.PC) for c in m.SystemBus.GetCPUs()]) "
         "+ ':' + BitConverter.ToString(SHA256.Create().ComputeHash(m.SystemBus.ReadBytes({addr}, {size}))) for m in ms])\"")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--build", action="append", required=True, metavar="NAME=DIR")
    p.add_argument("--workload", required=True)
    p.add_argument("--time", type=float, default=5.0, help="virtual seconds to run")
    p.add_argument("--uart", action="append", default=[], help="UART peripheral name to capture in every machine")
    p.add_argument("--memory", default="0x20000000:0x10000", help="ADDR:SIZE hashed in every machine")
    p.add_argument("--post", action="append", default=[])
    p.add_argument("--post-build", action="append", default=[], metavar="NAME:CMD")
    p.add_argument("--repeat", type=int, default=1, help="runs per build")
    p.add_argument("--machines", type=int, default=2, help="number of machines created by the workload")
    args = p.parse_args()

    addr, size = args.memory.split(":")
    outdir = tempfile.mkdtemp(prefix="detcheck-")
    records = {}
    for b in args.build:
        name, path = b.split("=", 1)
        for rep in range(args.repeat):
            tag = f"{name}-{rep}"
            capture = []
            for u in args.uart:
                # every machine gets its own file; `mach set` is done by index
                for i in range(args.machines):
                    capture.append(f'mach set {i}')
                    capture.append(f'sysbus.{u} CreateFileBackend @{outdir}/{tag}-m{i}-{u}.txt true')
            bench_args = argparse.Namespace(
                pre=[], post=args.post, after=[STATE.format(addr=addr, size=size)], around=[], mode="runfor",
                warmup=0, min_warmup_wall=0, measure=args.time, window=0, workload=args.workload, wrap="", profile_cmd=None,
                profile_out="", profile_delay=0, keep_logs=False)
            posts = [c.split(":", 1)[1] for c in args.post_build if c.split(":", 1)[0] == name]
            r = run(os.path.abspath(path), bench_args, posts, capture)
            state = list(r["after"].values())[0]
            uarts = {}
            for f in sorted(os.listdir(outdir)):
                if f.startswith(tag + "-"):
                    data = open(os.path.join(outdir, f), "rb").read()
                    uarts[f[len(tag) + 1:]] = (len(data), hashlib.sha256(data).hexdigest()[:16])
            records[tag] = {"state": state, "uarts": uarts, "capacity": r["capacity"]}
            print(f"{tag}: capacity {r['capacity']:.3f}\n  state: {state}\n  uarts: {uarts}", flush=True)

    ref_tag = next(iter(records))
    ref = records[ref_tag]
    ok = True
    for tag, rec in records.items():
        same = rec["state"] == ref["state"] and rec["uarts"] == ref["uarts"]
        ok &= same
        print(f"{tag} vs {ref_tag}: {'IDENTICAL' if same else 'DIFFERENT'}")
    print(f"outputs in {outdir}")
    json.dump(records, open(os.path.join(outdir, "records.json"), "w"), indent=1)
    return 0 if ok else 1


def run(build, bench_args, posts, capture):
    # Machines exist only after the workload is loaded, so UART capture is added to the per-build commands;
    # a machine without the given UART is skipped.
    original_cmd = renode_bench.Monitor.cmd

    def tolerant_cmd(self, command, timeout=600):
        try:
            return original_cmd(self, command, timeout)
        except RuntimeError:
            if "CreateFileBackend" in command:
                return ""
            raise

    renode_bench.Monitor.cmd = tolerant_cmd
    try:
        return renode_bench.run_once(build, bench_args, {}, list(posts) + capture)
    finally:
        renode_bench.Monitor.cmd = original_cmd


if __name__ == "__main__":
    sys.exit(main())
