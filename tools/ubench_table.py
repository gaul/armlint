#!/usr/bin/env python3
"""Tabulate tools/ubench -t outputs side by side: one column per file,
one row per kernel, each cell the median over loop offsets of the
kernel's cycles per operation (or, with -r, of its ratio to the group's
first kernel).

  tools/ubench_table.py [-r] [GROUP-PREFIX] tools/ubench_results/*.tsv
"""
import statistics
import sys


def load(path):
    name = path
    cells = {}
    for line in open(path):
        if line.startswith("# cpu"):
            name = line.rsplit(": ", 1)[-1].strip()
            name = name.replace("Apple ", "").replace(" (M1)", "")
        if line.startswith(("#", "group")):
            continue
        c = line.rstrip("\n").split("\t")
        if len(c) < 10:
            continue
        cells.setdefault((c[0], c[1]), []).append((float(c[5]), float(c[9])))
    return name, cells


def main(argv):
    ratio = "-r" in argv
    args = [a for a in argv if a != "-r"]
    files = [a for a in args if a.endswith(".tsv")]
    prefixes = [a for a in args if not a.endswith(".tsv")]
    if not files:
        sys.exit(__doc__)
    runs = [load(f) for f in files]
    keys = []
    for _, cells in runs:
        for k in cells:
            if k not in keys:
                keys.append(k)
    print("%-28s" % "group/kernel" + "".join("%14s" % n for n, _ in runs))
    last = None
    for g, k in keys:
        if prefixes and not any(g.startswith(p) for p in prefixes):
            continue
        if g != last:
            print()
            last = g
        row = "%-28s" % (g + "/" + k)[:28]
        for _, cells in runs:
            if (g, k) in cells:
                v = statistics.median(x[1 if ratio else 0] for x in cells[(g, k)])
                row += "%14.2f" % v
            else:
                row += "%14s" % "-"
        print(row)


if __name__ == "__main__":
    main(sys.argv[1:])
