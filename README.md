# tswift

Microsoft's TypeScript compiler, ported from Go to Swift and tuned for Apple silicon. Mac only.

Based on TypeScript 7.1.2, commit `715a8bf8d11b6ffac48be74167ea8caefa09e7a7`.

## Status

| Part | State |
| --- | --- |
| Scanner and parser | working |
| Binder | working |
| Module resolution and `tsconfig.json` | working, with project references |
| Checker | working: 14,060 of the 14,115 cases of Microsoft's that are run match, 1,739 are skipped |
| Completions for editors | working, with names that still need an import |
| Errors and warnings for editors | working, while the text is edited |
| Errors about declaration files, other help for editors | not started |

## Speed

Faster than `tsc` everywhere, faster than `tsrs` on most projects, and about even with `tsrs --fast`. See [BENCHMARKS.md](BENCHMARKS.md) for 23 projects.

## Use

```bash
swift build -c release
.build/release/tswift            # lists the commands
.build/release/tswift check <project> .reference/typescript/tsc/internal/bundled/libs
.build/release/tswift problems <project> .reference/typescript/tsc/internal/bundled/libs   # what an editor shows, and how long it takes
```

As a library: add this folder as a local package and `import TSwift`. It has to be a local one, because release
builds turn off a runtime check with a compiler flag that Swift does not allow in packages with a version.

### In an editor

```swift
import TSwift
import TypeScriptLibrary  // TypeScript's own lib.*.d.ts files, so that `libraryDirectory` can be left out

let session = ProjectSession(path: folder)  // loads the project, so not on the main thread
session?.setText(text, of: path)                                         // after each edit
let list = session?.completions(in: path, at: offset)                    // offsets are in UTF-16 units
let edits = session?.edits(for: item, in: path)                          // when an item is picked: the import it needs
let problems = session?.problems(in: path)                               // the errors and warnings of one file
```

- Files that were never given with `setText` are read from disk. `close` goes back to that.
- `list.word` is what an item replaces, unless it has a `replacement` of its own. It puts in `insertText`, or else its `label`.
- The list has everything in the file that fits the place, whatever is typed of the word so far. The editor filters by the
  word, with `filterText` or else `label`, and sorts by `sortText` and then by `label`.
- Names that would have to be imported say where from in `importPath`. They only come once a letter is typed, and only those
  that have the typed letters in that order. So ask with the first letter of a word, and again when the word gets shorter.
- `edits` are places in the text from before the item is put in. Apply them from the last to the first, together with the item.
- What packages export is read in the background after the project is loaded. Until then `list.isComplete` is false: ask again
  a moment later. `waitForImports()` waits for it.
- With `allowsNewNames`, something new can be typed just as well, so only Return and Tab should pick an item.
- One session is one `tsconfig.json`. `ProjectSession.configuration(for:)` finds the one a file belongs to.
- `problems` has the errors `check` finds, and warns about what is unused or deprecated. Unused parameters are left out.
  An edit can change the problems of other files too, so ask again for each file that is on screen.
- Xcode builds this package optimized in debug builds as well, because it is up to 30 times slower without.

## Layout

- `Sources/TSwift/Core`: the memory region, text and small helpers.
- `Sources/TSwift/Scanner`, `Parser`, `AST`, `SourceFile`: source text to syntax tree.
- `Sources/TSwift/Symbols`, `Binder`: declarations, scopes and control flow.
- `Sources/TSwift/Program`: options, finding files and modules, checking on several threads.
- `Sources/TSwift/Checker`: the type checker. `Converted` started as a machine translation and is edited by hand.
- `Sources/TSwift/LanguageService`: a project that stays loaded, and what can be typed at a place in it.
- `Sources/TypeScriptLibrary`: Microsoft's `lib.*.d.ts` files, unchanged, with their license.
- `Sources/TSwift/*/Generated`: written by `tswift-gen` from Microsoft's own tables. Do not edit.

```bash
.build/debug/tswift-gen .reference/typescript Sources/TSwift
```

The original source goes in `.reference/typescript`, which is not part of this repository.

## License

Apache 2.0. See `LICENSE` and `NOTICE`.
