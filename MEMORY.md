# Where the memory goes

Notes for picking up the work on memory. Measured on VS Code (`microsoft/vscode` at `de0d409b5`, folder `src`, 12,869 files), 28 December 2026.

| | One thread | All threads |
| --- | ---: | ---: |
| tswift before (`bd4ee55`) | 3.6 GB | 4.0 GB |
| after releasing source texts (`a184fc2`) | 3.40 GB | 3.79 GB |
| tswift now | 3.35 GB | 3.76 GB |
| with checkers on all cores | 3.35 GB | 4.23 GB |
| without the trees of files that nobody imports | 2.80 GB | 3.61 GB |
| with smaller types | 2.76 GB | 3.60 GB |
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
- The tree and the symbols of a file go once it is checked without errors, if no other file can get to it (`LeafFiles`). In VS Code
  those are 3,528 of 12,869 files, mostly tests. Their addresses are not used again, because caches go by address. Whatever loops
  over all files of a program has to ask `SourceFile` rather than its node. To find what does not, protect the pages in
  `ChunkPool.retire` with `mprotect(PROT_NONE)` and check the projects and Microsoft's cases, with and without `--no-cache`.
  Projects with `declaration` keep all trees, as the errors about declaration files come last.
- Types have three slots less. The kind shares one with the number, and the identity for nested types is in the record.
- What a file imports is a sorted list instead of a dictionary (`ModuleTable`), with details only for the modules that have any
  (`ResolvedModule`). The answers of the module resolver are dropped once the program is complete (`forgetModules`, only in the
  command-line tool, as an editor asks again). What Swift itself allocates went from 111 to 56 MB.

On all threads the peak differs by up to 0.2 GB from run to run, so small gains only show on one thread.

## Ideas, largest first

Gains are estimates for VS Code.

| Idea | Gain | Effort |
| --- | ---: | --- |
| Syntax nodes without fields that are nearly always empty (`?.`, type arguments, flow) | 50 to 100 MB | Large. The generated layouts in `AST/Generated` change. |

Tried or looked into, and not worth it:

- Object types without the slots for members until those are resolved. Of 2.2 million, 1.8 million get members.
- Count and flags of a list of nodes in one slot: 17 MB, but every loop over nodes has to take them apart, which is 1% more work.
- Inference contexts freed after a call: at most 45 MB. Types, checks that were put off and the contexts of outer calls can all still
  lead to one, and missing one of these would change types without a sign.

This would still leave tswift above `tsrs` on this project. Getting level would take a different design, such as giving
back what a checker made for the inside of a function once that is checked.

# Where the time goes

Found on 28 December 2026, comparing VS Code with `tsrs` 7.1.0.

- One call in `mapSessionEvents.test.ts` asked for the same inference, with 168 results, 378 times: 53 million steps. `KnownInferences`
  now remembers those with up to 1,024 results, which took a tenth off one thread. After that the profile is flat.
- The number of checkers. Each works out many of the same types again, 300 to 500 ms of them in T3 Code. So the slow cores used to
  wait until the first megabyte showed whether they were worth it. Now checkers tell each other what the type of a variable or
  function came to (`SharedTypes`, an idea from `tsrs --fast`), and all cores start at once. T3 Code's server got 12% faster, Cal.com
  10% and VS Code 4%, for more memory: 3.0 instead of 2.2 GB in T3 Code's server, 1.3 instead of 1.1 GB in Cal.com, the same in VS
  Code. Unlike in `tsrs`, a checker only passes on a type that doesn't depend on what it was in the middle of, and that came without
  errors in other files. In a run that worked out all of those again to compare, none differed in 23 projects. Not passed on yet: types
  of object literals, and most of what is asked for while another call is resolved. They are most of what is still done twice.
- Files that import nearly everything (`FileOrder.markTop`) stay with one thread each. Taken over by others, they made T3 Code's
  server 38% slower on ten threads.
- Vue's types name the props of all events (`onClick`) with an `as` clause. Whether such names are generic was asked thousands of
  times, and each time made all of them again: a fifth of one thread. The answers are now kept (`isGenericName`).
- NestJS checks the declaration files of its packages. Eight threads took one of Mongoose's each, and all worked out the same types.
  Files of a package now stay with one thread, which also halved the memory. Doing the same for files that import each other in a
  circle made VS Code 7% and Vue 8% slower.
- One file can hold up all threads. In Next.js that was `types.d.ts` of `@modelcontextprotocol/sdk`, 2.9 MB that a tool wrote: one thread
  took 175 ms while the others were done after 130. Declaration files that long are now checked in parts (`SplitFile`, an idea from
  `tsrs --fast`), which made Next.js 21% and NestJS 8% faster.
- Mongoose's types take one thread 60 to 80 ms. It got to them after 40 ms of other packages, when the rest was nearly done. The longest
  packages now come first, and threads that are done take over the others.
- Threads that retain and release the same object hold up each other, as each has to get the count from the last one. Asking a program
  for the module format of a file did that to `CompilerOptions` and the dictionary of files, for a tenth of all time in VS Code on ten
  threads, and nothing to see on one. Formats are now numbers, and the tables of a program are in the heap (`Program`), which made VS
  Code 10% faster. To find more of this, compare how long each function takes on ten threads and on one. `unowned(unsafe)` for the
  options of a checker made it four times slower: Swift then retains them at each use, which it leaves out for a normal property.
- The recorded profile (`Profile/tswift.profdata`) only counts for functions whose branches are what they were. One more `if` in
  `newType` made Solid run 1.4% more instructions and take 2% longer. After changes to busy functions compare the instructions
  (`/usr/bin/time -l`), which hardly vary from run to run, unlike the time. Then record a new profile (`tswift-profile`): after
  `SharedTypes` that turned 2% more instructions in VS Code into 1% less. Adding VS Code to the recorded projects took off another
  1 to 3% in all of them.
- `--no-cache` and normal first runs differ: a normal one keeps its checkers to save results after the errors are printed. Time both.
- Leaving the checkers to the end of the process, instead of closing them, made short runs 1 to 5% slower.
