#!/usr/bin/env python3
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
# Extracts the given functions from tlib's tcg/aarch64/tcg-target.c so that the test can compile them
# without the rest of TCG:  extract.py <tcg-target.c> name [name ...] > emitters.inc
import re
import sys

src = open(sys.argv[1]).read()
found = []
for name in sys.argv[2:]:
    m = re.search(r'^static (?:inline )?[^\n;{]*\b%s\(.*?^}\n' % re.escape(name), src, re.S | re.M)
    if not m:
        sys.exit('function %s not found' % name)
    found.append((m.start(), m.group(0)))
# in the order of the source file, so that every function is defined before it is used
for _, text in sorted(found):
    print(text)
