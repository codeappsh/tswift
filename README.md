# tswift

Microsoft's TypeScript compiler, ported from Go to Swift and tuned for Apple silicon. Mac only.

Based on TypeScript 7.1.2, commit `715a8bf8d11b6ffac48be74167ea8caefa09e7a7`.

## Status

| Part | State |
| --- | --- |
| Scanner and parser | working |
| Binder | working |
| Checker, module resolution, language service | not started |

## Use

```bash
swift build -c release
.build/release/tswift            # lists the commands
```

As a library: add this folder as a local package and `import TSwift`.

## Layout

- `Sources/TSwift/Core`: the memory region, text and small helpers.
- `Sources/TSwift/Scanner`, `Parser`, `AST`, `SourceFile`: source text to syntax tree.
- `Sources/TSwift/Symbols`, `Binder`: declarations, scopes and control flow.
- `Sources/TSwift/*/Generated`: written by `tswift-gen` from Microsoft's own tables. Do not edit.

```bash
.build/debug/tswift-gen .reference/typescript Sources/TSwift
```

The original source goes in `.reference/typescript`, which is not part of this repository.

## License

Apache 2.0. See `LICENSE` and `NOTICE`.
