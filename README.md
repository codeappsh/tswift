# tswift

Microsoft's TypeScript compiler, ported from Go to Swift and tuned for Apple silicon. Mac only.

Based on TypeScript 7.1.2, commit `715a8bf8d11b6ffac48be74167ea8caefa09e7a7`.

## Status

| Part | State |
| --- | --- |
| Scanner and parser | working |
| Binder | working |
| Module resolution and `tsconfig.json` | working, without project references |
| Checker | working: 13,952 of the 14,133 cases of Microsoft's that are run match, 1,721 are skipped |
| Errors about declaration files, language service | not started |

## Use

```bash
swift build -c release
.build/release/tswift            # lists the commands
.build/release/tswift check <project> .reference/typescript/tsc/internal/bundled/libs
```

As a library: add this folder as a local package and `import TSwift`. It has to be a local one, because release
builds turn off a runtime check with a compiler flag that Swift does not allow in packages with a version.

## Layout

- `Sources/TSwift/Core`: the memory region, text and small helpers.
- `Sources/TSwift/Scanner`, `Parser`, `AST`, `SourceFile`: source text to syntax tree.
- `Sources/TSwift/Symbols`, `Binder`: declarations, scopes and control flow.
- `Sources/TSwift/Program`: options, finding files and modules, checking on several threads.
- `Sources/TSwift/Checker`: the type checker. `Converted` started as a machine translation and is edited by hand.
- `Sources/TSwift/*/Generated`: written by `tswift-gen` from Microsoft's own tables. Do not edit.

```bash
.build/debug/tswift-gen .reference/typescript Sources/TSwift
```

The original source goes in `.reference/typescript`, which is not part of this repository.

## License

Apache 2.0. See `LICENSE` and `NOTICE`.
