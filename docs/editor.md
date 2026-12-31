# TSwift in an editor

Add this folder to your app as a local package. It has to be a local one, because release builds turn off a runtime check with a
compiler flag that Swift does not allow in packages with a version. An app made with Xcode needs macOS 27.

```swift
import TSwift
import TypeScriptLibrary  // TypeScript's own lib.*.d.ts files, so that `libraryDirectory` can be left out

let session = ProjectSession(path: folder)  // loads the project, so not on the main thread
session?.setText(text, of: path)                                         // after each edit
let list = session?.completions(in: path, at: offset)                    // offsets are in UTF-16 units
let edits = session?.edits(for: item, in: path)                          // when an item is picked: the import it needs
let problems = session?.problems(in: path)                               // the errors and warnings of one file
let found = session?.definitions(in: path, at: offset)                   // where the name there is defined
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
- `found.word` is the name that was asked about, and `found.places` has at least one path and range. An empty range means the whole
  file, as for the path in an import. There are several places for what is declared in parts. Packages with a `.d.ts.map` lead to their
  source if it is there. Nothing is worked out until you ask, so checking stays as fast.
- One session is one `tsconfig.json`. `ProjectSession.configuration(for:)` finds the one a file belongs to.
- Files without one can still get suggestions, from `ProjectSession(looseFilesIn: folder)`. It only has the files you give it with
  `setText` and what they import, so it stays small in large folders. Give it the folder of their `package.json`.
- `problems` has the errors `check` finds, and warns about what is unused or deprecated. Unused parameters are left out.
  An edit can change the problems of other files too, so ask again for each file that is on screen.
- Xcode builds this package optimized in debug builds as well, because it is up to 30 times slower without.
