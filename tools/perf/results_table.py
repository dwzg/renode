#!/usr/bin/env python3
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
# Prints a Markdown table (one row per label, one column per build) from the JSON lines written by renode_bench.py:
#
#   tools/perf/results_table.py results.jsonl [--median] [--label SUBSTRING ...]
#
# Cells are mean ± sample standard deviation (or the median with --median) and the factor to the first build.
import argparse
import collections
import json
import statistics

parser = argparse.ArgumentParser()
parser.add_argument('file')
parser.add_argument('--median', action='store_true', help='print the median instead of mean ± sd')
parser.add_argument('--label', action='append', default=[], help='only labels that contain this text')
args = parser.parse_args()

values = collections.OrderedDict()
builds = []
for line in open(args.file):
    record = json.loads(line)
    label = record['label']
    if args.label and not any(text in label for text in args.label):
        continue
    if record['build'] not in builds:
        builds.append(record['build'])
    values.setdefault(label, collections.OrderedDict()).setdefault(record['build'], []).append(record['capacity'])


def digits(value):
    return 2 if value >= 10 else 3


print('| Workload | ' + ' | '.join(builds) + ' |')
print('|---|' + '---|' * len(builds))
for label, per_build in values.items():
    cells = []
    first = None
    for build in builds:
        runs = per_build.get(build)
        if not runs:
            cells.append('–')
            continue
        center = statistics.median(runs) if args.median else statistics.mean(runs)
        if first is None:
            first = center
        d = digits(center)
        if args.median:
            text = f'{center:.{d}f}'
        else:
            sd = statistics.stdev(runs) if len(runs) > 1 else 0.0
            text = f'{center:.{d}f} ± {sd:.{d}f}'
        if center is not first:
            text += f' ({center / first:.2f}×)'
        cells.append(text)
    n = max(len(runs) for runs in per_build.values())
    print(f'| {label} (n={n}) | ' + ' | '.join(cells) + ' |')
