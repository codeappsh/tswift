# Notes on speed and memory

What to know before changing how tswift uses memory or threads. Current numbers are in [BENCHMARKS.md](BENCHMARKS.md).

## Rules

- **Freed files:** the tree and symbols of a file that nobody imports go once it is checked without errors (`LeafFiles`). Whatever loops over
  all files of a program has to ask `SourceFile`, not its node. To find what doesn't, protect the pages in `ChunkPool.retire` with
  `mprotect(PROT_NONE)`, then check the projects and Microsoft's cases, with and without `--no-cache`.
- **Addresses:** those of freed files are never used again, because caches go by address.
- **Shared types:** a checker only passes on a type (`SharedTypes`) that doesn't depend on what it was in the middle of, and that came
  without errors in other files.
- **Reference counts:** threads that retain the same object hold each other up, which shows on ten threads and not on one. Keep what all
  threads read in the heap or as numbers (`Program`).
- **Recorded profile:** it only counts for functions whose branches are unchanged. After changing a busy function, compare instructions with
  `/usr/bin/time -l`, then record again with `tswift-profile`.
- **Timing:** time runs with and without `--no-cache`. A normal first run also keeps its checkers to save results.

## Tried, and not worth it

| Idea | Why not |
| --- | --- |
| Object types without slots for members until they are resolved | 1.8 of 2.2 million get members |
| Count and flags of a node list in one slot | Saves 17 MB on VS Code, for 1% more work |
| Inference contexts freed after a call | Saves at most 45 MB, and a missed reference would change types without a sign |
| `unowned(unsafe)` for the options of a checker | Four times slower, as Swift then retains them at each use |
| Files that import nearly everything, shared between threads (`FileOrder.markTop`) | T3 Code's server got 38% slower |
| Files that import each other in a circle, kept on one thread | VS Code got 7% and Vue 8% slower |
| Checkers left to the end of the process | Short runs got 1 to 5% slower |

## Still open

- Syntax nodes without fields that are nearly always empty (`?.`, type arguments, flow): an estimated 50 to 100 MB on VS Code. The generated
  layouts in `AST/Generated` would change.
- Types of object literals, and most of what is asked for while a call is resolved, are not shared between checkers. That is most of what is
  still worked out twice.
- Using as little memory as `tsrs` would take a different design, such as giving back what a checker made inside a function once it is checked.
- `Profile/tswift.profdata` has paths with the username of the Mac that recorded it. Record the next one from a neutral folder, such as
  `/tmp/tswift`, when everything is rebuilt and tested anyway.
