#!/usr/bin/env python3
"""Runs Microsoft's test cases with the release build and compares the errors with Microsoft's own results.

usage: scripts/cases.py [--update] [<text in the path of a case>]

Compares the code, file, line and column of each error. Fails if the cases that differ are not those in
known-differences.txt, which --update writes anew. Also lists what changed since the last full run, texts included.
Needs Microsoft's source in .reference/typescript, see AGENTS.md. TSWIFT names another binary than the release build.
"""
import collections, json, os, queue, re, subprocess, sys, tempfile, threading
from pathlib import Path

root = Path(__file__).resolve().parent.parent
reference = root / ".reference/typescript"
data = reference / "tsc/testdata"
binary = os.environ.get("TSWIFT", str(root / ".build/release/tswift"))
known_path = root / "scripts/known-differences.txt"
last_path = root / ".build/cases.json"
seconds_without_output = 30
batch_size = 40

ERROR = re.compile(r"^(?:(.+?)\((\d+|--),(\d+|--)\): )?error TS(\d+):")


def place(line):
    match = ERROR.match(line)
    return match and tuple(part or "" for part in match.groups())


def expected(name, baselines):
    """The errors in Microsoft's result. A case without a file has none."""
    path = baselines.get(name)
    if not path:
        return set()
    text = path.read_text(errors="replace").replace("\r\n", "\n")
    text = re.sub(r"\x1b\[[0-9;]*m", "", text)
    text = re.sub(r"^(\S.*?):(\d+):(\d+) - error TS", r"\1(\2,\3): error TS", text, flags=re.M)
    return {found for line in text.split("\n\n\n")[0].split("\n") if (found := place(line))}


def run_batch(cases, results):
    """Runs cases in one process. Goes on after the case that made it crash or hang."""
    while cases:
        with tempfile.NamedTemporaryFile("w", suffix=".list") as names:
            names.write("\n".join(map(str, cases)) + "\n")
            names.flush()
            process = subprocess.Popen([binary, "cases", str(reference), names.name], stdout=subprocess.PIPE,
                                       stderr=subprocess.DEVNULL, text=True, errors="replace")
            timer = None

            def restart_timer():
                nonlocal timer
                if timer:
                    timer.cancel()
                timer = threading.Timer(seconds_without_output, process.kill)
                timer.daemon = True
                timer.start()

            restart_timer()
            done, current, lines = 0, None, []
            for line in process.stdout:
                restart_timer()
                line = line.rstrip("\n")
                if line.startswith("@@ "):
                    if current is not None:
                        results[current] = lines
                    current, lines = (None if line == "@@ done" else line[3:]), []
                    done += line == "@@ done"
                elif current is not None:
                    lines.append(line)
            process.wait()
            timer.cancel()
        if done < len(cases):
            results[current or cases[done].stem] = ["crashed or hung"]
            done += 1
        cases = cases[done:]


def run(cases):
    results, batches = {}, queue.Queue()
    for start in range(0, len(cases), batch_size):
        batches.put(cases[start:start + batch_size])

    def work():
        while True:
            try:
                batch = batches.get_nowait()
            except queue.Empty:
                return
            run_batch(batch, results)

    threads = [threading.Thread(target=work) for _ in range(os.cpu_count() or 8)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    return results


def main():
    arguments = sys.argv[1:]
    updates = "--update" in arguments
    words = [argument for argument in arguments if argument != "--update"]
    if len(words) > 1 or any(word.startswith("-") for word in words) or (updates and words):
        sys.exit(__doc__)
    if not data.is_dir():
        sys.exit(f"{reference} is missing. AGENTS.md says how to get it.")
    if not os.access(binary, os.X_OK):
        sys.exit(f"{binary} is missing. Run: swift build -c release")

    cases = sorted(path for folder in ("compiler", "conformance") for path in (data / "tests/cases" / folder).rglob("*")
                   if path.suffix in (".ts", ".tsx") and (not words or words[0] in str(path.relative_to(data))))
    if not cases:
        sys.exit("no such case")
    results = run(cases)
    baselines = {path.name.removesuffix(".errors.txt"): path for folder in ("compiler", "conformance")
                 for path in (data / "baselines/reference" / folder).glob("*.errors.txt")}

    counts, differing = collections.Counter(), {}
    for name, lines in results.items():
        if lines and lines[0].startswith("skipped"):
            counts["skipped"] += 1
            continue
        found, wanted = {error for line in lines if (error := place(line))}, expected(name, baselines)
        if lines == ["crashed or hung"] or found != wanted:
            counts["differ"] += 1
            differing[name] = (sorted(wanted - found), sorted(found - wanted), lines)
        else:
            counts["match"] += 1
    print(f"{counts['match']} match, {counts['differ']} differ, {counts['skipped']} skipped")

    if updates:
        known_path.write_text("".join(name + "\n" for name in sorted(differing)))
    known = set(known_path.read_text().splitlines()) if known_path.exists() else set()
    new = sorted(set(differing) - known)
    fixed = sorted(name for name in known if name in results and name not in differing)
    for name in new:
        missing, extra, lines = differing[name]
        print(f"\nnow differs: {name}")
        if lines == ["crashed or hung"]:
            print("  crashed or hung")
        for label, errors in (("missing", missing), ("extra", extra)):
            for file, line, column, code in errors:
                print(f"  {label}: {file}({line},{column}) TS{code}")
    for name in fixed:
        print(f"\nnow matches: {name}")
    if fixed:
        print("\nRun with --update to take these off the list.")

    if not words:
        if last_path.exists():
            last = json.loads(last_path.read_text())
            changed = sorted(name for name in last.keys() | results.keys() if last.get(name) != results.get(name))
            print(f"{len(changed)} changed since the last run", *changed[:20])
        last_path.write_text(json.dumps(results))
    sys.exit(bool(new or fixed))


main()
