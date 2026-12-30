#!/usr/bin/env python3
"""Compares two builds of tswift on real projects: the errors they report, and the work and time they take.

usage: scripts/compare.py <old binary> <new binary> <project>...

A project is a folder with a tsconfig.json, or a configuration file. Install its packages first.
Copy .build/release/tswift somewhere before a change to have the old binary.

Instructions are counted on one thread and vary by about 0.1%, so trust them for small differences. Times are for all
cores and vary by a few percent, so close other programs and build nothing meanwhile. Fails if any errors differ.
"""
import os, re, statistics, subprocess, sys, time
from pathlib import Path

libraries = Path(__file__).resolve().parent.parent / "Sources/TypeScriptLibrary/Declarations"
rounds = 6


def check(binary, project, threads):
    start = time.perf_counter()
    result = subprocess.run(["/usr/bin/time", "-l", binary, "check", project, libraries, threads, "--no-cache"],
                            capture_output=True, text=True, errors="replace")
    milliseconds = (time.perf_counter() - start) * 1000
    instructions = re.search(r"(\d+)\s+instructions retired", result.stderr)
    # 2 means that there are errors. The time that the checker reports itself comes first in stderr.
    if result.returncode not in (0, 2) or not instructions or "files, " not in result.stderr:
        sys.exit(f"{binary} failed on {project}:\n{result.stdout[-500:]}{result.stderr[-1500:]}")
    return (result.stdout, result.returncode), int(instructions[1]), milliseconds


def change(old, new):
    return f"{(new / old - 1) * 100:+.1f}%"


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    old, new = (os.path.abspath(path) for path in sys.argv[1:3])
    is_same = True
    for project in map(os.path.abspath, sys.argv[3:]):
        alone = {binary: check(binary, project, "1") for binary in (old, new)}
        together = {old: [], new: []}
        for index in range(rounds):
            for binary in (old, new) if index % 2 else (new, old):
                together[binary].append(check(binary, project, "0"))
        reports = {alone[old][0]} | {run[0] for run in together[old]}
        reports_new = {alone[new][0]} | {run[0] for run in together[new]}
        same = reports == reports_new and len(reports) == 1
        is_same = is_same and same
        times = [statistics.median(run[2] for run in together[binary]) for binary in (old, new)]
        print(f"{project}\n  errors: {'the same' if same else 'DIFFERENT'}"
              f"\n  instructions: {alone[old][1] / 1e9:.2f} to {alone[new][1] / 1e9:.2f} billion ({change(alone[old][1], alone[new][1])})"
              f"\n  time: {times[0]:.0f} to {times[1]:.0f} ms ({change(*times)})", flush=True)
    sys.exit(not is_same)


main()
