# Working on TSwift

Based on TypeScript 7.1.2, commit `715a8bf8d11b6ffac48be74167ea8caefa09e7a7`.

## Build

You need a Mac with Apple silicon, macOS 26 and Swift 6.2 or later.

```bash
git clone https://github.com/codeappsh/tswift && cd tswift
swift build -c release
.build/release/tswift check ~/path/to/project Sources/TypeScriptLibrary/Declarations
```

## Commands

```bash
.build/release/tswift                                                              # lists the commands
.build/release/tswift problems <project> Sources/TypeScriptLibrary/Declarations    # what an editor shows, and how long it takes
```

## Microsoft's test cases

Of the 14,115 cases that are run, 14,060 match. Another 1,739 are skipped, such as those for options that TypeScript 7 removed.

## Layout

- `Sources/TSwift/Core`: the memory region, text and small helpers.
- `Sources/TSwift/Scanner`, `Parser`, `AST`, `SourceFile`: source text to syntax tree.
- `Sources/TSwift/Symbols`, `Binder`: declarations, scopes and control flow.
- `Sources/TSwift/Program`: options, finding files and modules, checking on several threads.
- `Sources/TSwift/Checker`: the type checker, in folders by topic.
- `Sources/TSwift/LanguageService`: a project that stays loaded, and what can be typed at a place in it.
- `Sources/TypeScriptLibrary`: Microsoft's `lib.*.d.ts` files, unchanged, with their license.
- `Sources/TSwift/*/Generated`: written by `tswift-gen` from Microsoft's own tables. Do not edit.

```bash
.build/debug/tswift-gen .reference/typescript Sources/TSwift
```

The original source goes in `.reference/typescript`, which is not part of this repository.
