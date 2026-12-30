# Working on TSwift

TSwift is a Swift port of Microsoft's TypeScript 7.1.2 type checker, for Macs with Apple silicon. It is a command (`tswift`) and a Swift
package for editors (`TSwift`, `TypeScriptLibrary`).

## Rules

- **Same errors as Microsoft.** When behavior is in question, their Go source decides, not the documentation. Port what it does.
- **No project gets slower.** Read [MEMORY.md](MEMORY.md) before changing memory, threads or a busy function. It also lists what was tried
  and didn't help.
- **Never edit a `Generated` folder.** Change `Sources/tswift-gen` and run it.
- **No dependencies, and only Swift** in `Sources`.
- **`Sources/TSwift` stays one module.** The optimizer needs to see all of it.
- **Keep the README for people.** What only helps with working on the code goes here.

## Where things are

In `Sources/TSwift`, in the order of a check:

| Folder | What it does |
| --- | --- |
| `Core`, `Collections` | Memory, text, threads, maps and lists |
| `Scanner`, `Parser`, `AST`, `SourceFile` | Source text to syntax tree |
| `Symbols`, `Binder` | Declarations, scopes and control flow |
| `Program` | `tsconfig.json`, finding files and modules, checking on several threads, saved results |
| `Checker/Checks` | Checks statements, expressions, classes and calls, and reports errors |
| `Checker/Types` | Makes, compares, infers and narrows types |
| `Checker/Symbols` | Merges and resolves symbols, imports and aliases |
| `Checker/Names` | Writes types as text |
| `Checker/Syntax` | Questions about syntax nodes that the checker asks |
| `DeclarationFiles` | Errors that only show when `.d.ts` files are made |
| `LanguageService` | `ProjectSession`, for editors: completions, definitions, imports and live errors |
| `Tool` | What the commands of `tswift` do |

`Sources/TypeScriptLibrary/Declarations` has Microsoft's `lib.*.d.ts` files, unchanged. `npm/` packs the npm packages.

Most checker functions have the same name as in Microsoft's Go source, so search for the name there. `checker.go` is split by topic over the
`Checker+….swift` files. Put new code in the file for its topic, and start a new file rather than let one grow past about 2,000 lines.

## Microsoft's source

The tests and the generator need it. It goes in `.reference/`, which git ignores:

```bash
git clone --filter=blob:none https://github.com/microsoft/TypeScript .reference/typescript
git -C .reference/typescript checkout 715a8bf8d11b6ffac48be74167ea8caefa09e7a7
```

The checker is in `.reference/typescript/tsc/internal/checker`.

## Build and check

```bash
swift build -c release    # about 3 minutes; debug builds check projects 30 times slower
swift test
scripts/cases.py          # Microsoft's 14,115 test cases, in about 10 seconds
scripts/cases.py jsx      # only those with "jsx" in their path
scripts/compare.py <old binary> <new binary> <project>...    # errors, instructions and time of two builds
```

- `cases.py` uses the release build, so build first. It fails if anything differs that isn't in `scripts/known-differences.txt`. If a
  change makes one of those match, run it with `--update`.
- Copy `.build/release/tswift` before a change to compare with it. Trust the instruction counts for small differences, and times only
  when nothing else runs.
- Try one project: `.build/release/tswift check <project> Sources/TypeScriptLibrary/Declarations`. `tswift` alone lists all commands.
- After a change to the tables: `swift run tswift-gen .reference/typescript Sources/TSwift`.

## Before you finish

1. `swift test` and `scripts/cases.py` pass.
2. For changes to `Sources/TSwift`, `scripts/compare.py` shows the same errors on a real project, and no more work.
