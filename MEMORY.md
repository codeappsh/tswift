# Where the memory goes

Notes for picking up the work on memory. Measured on VS Code (`microsoft/vscode` at `de0d409b5`, folder `src`, 12,869 files), 28 December 2026.

| | One thread | All threads |
| --- | ---: | ---: |
| tswift before (`bd4ee55`) | 3.6 GB | 4.0 GB |
| after releasing source texts (`a184fc2`) | 3.40 GB | 3.79 GB |
| tswift now | 3.35 GB | 3.76 GB |
| `tsrs` 7.1.0 | 2.4 GB | 2.7 GB |

After loading it is 1.75 GB. From there it grows evenly with what is checked, by as much again on one thread, as nothing a checker
makes is freed before the end. It makes about as many types and symbols as `tsc` does (4.6 and 7 million), so there is no single leak.

## What it is made of (one thread, before)

| Part | Size | |
| --- | ---: | --- |
| Syntax nodes | 961 MB | 29.5 million, 33 bytes each. A third are identifiers (28 bytes). |
| Lists of nodes | 121 MB | 5.4 million, with 16 bytes each before the first node |
| Symbols of files, and their tables | about 380 MB | |
| Source text | 258 MB | |
| Paths, imports and what they lead to (now about 25 MB) | about 80 MB | Swift dictionaries and strings in `ProgramFile` and `ModuleResolver` |
| Maps of checkers | about 400 MB | Relations 65 MB, caches by node or type, and what maps leave behind when they grow |
| Types | 350 MB | 2.2 million object types with 72 bytes each |
| Lists of checkers | about 240 MB | |
| Results by node or symbol | about 190 MB | |
| Symbols of checkers | 144 MB | 2.8 million |
| Signatures, mappers, inference contexts | about 160 MB | |

## Done

- The text of a file is released once it is checked without errors, or not checked at all, and read again if anyone asks (`FileText`).
- What is only kept to not work out the same twice within a file is emptied after each file (`forgetFlow`).
- What a file imports is a sorted list instead of a dictionary (`ModuleTable`), with details only for the modules that have any
  (`ResolvedModule`). The answers of the module resolver are dropped once the program is complete (`forgetModules`, only in the
  command-line tool, as an editor asks again). What Swift itself allocates went from 111 to 56 MB.

On all threads the peak differs by up to 0.2 GB from run to run, so small gains only show on one thread.

## Ideas, largest first

Gains are estimates for VS Code.

| Idea | Gain | Effort |
| --- | ---: | --- |
| Object types without the slots for members until those are resolved | 50 to 80 MB | Medium. All access goes through `Type+Members`. |
| Syntax nodes without fields that are nearly always empty (`?.`, type arguments, flow) | 50 to 100 MB | Large. The generated layouts in `AST/Generated` change. |
| Count and flags of a list of nodes in one slot | 20 MB | Small |
| Inference contexts freed when no mapper refers to them | up to 45 MB | Risky, as types can keep their mapper |

All of these together would still leave tswift above `tsrs` on this project. Getting level would take a different design, such as giving
back what a checker made for the inside of a function once that is checked.
