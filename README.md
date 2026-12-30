# TSwift

<p>
<a href="https://www.npmjs.com/package/@codeappsh/tswift"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/badges/npm-dark.svg"><img alt="npm package" src="docs/badges/npm-light.svg"></picture></a>
<a href="#get-started"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/badges/macos-dark.svg"><img alt="macOS 26 or later" src="docs/badges/macos-light.svg"></picture></a>
<a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/badges/license-dark.svg"><img alt="License: Apache 2.0" src="docs/badges/license-light.svg"></picture></a>
</p>

TypeScript type checker built for Mac.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/speed-dark.svg">
  <img alt="Seconds for a full type check. VS Code: tsc 6.41, tsrs 2.39, TSwift 1.55. Effect: tsc 2.55, tsrs 1.21, TSwift 0.53. Solid: tsc 1.53, tsrs 0.46, TSwift 0.34." src="docs/speed-light.svg">
</picture>

## Built for Mac

TSwift is written in native Swift and highly optimized for Mac.

- **Designed for Apple silicon:** uses every core, the fast ones first.
- **Small and native:** 8 MB of pure Swift, with no dependencies.
- **Light in the background:** indexes on the efficient cores and gives back unused memory.
- **Ready for Mac apps:** completions, auto-imports and live errors, as a Swift package.

## Benchmarks

TSwift is a port of Microsoft's TypeScript 7.1.2. Its results match in 99.6% of the 14,115 Microsoft test cases that we run.
It's tuned with recordings of real projects, which saves 12 to 18% of the work. A second check with no changes takes less than 35 ms for all
projects below.

| Project | tsc | tsrs | tsrs `--fast` | TSwift | vs. tsc | vs. tsrs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Effect](https://github.com/Effect-TS/effect) | 2,551 | 1,211 | 737 | **533** | 4.8× | 2.3× |
| [Solid](https://github.com/solidjs/solid) | 1,533 | 458 | 407 | **345** | 4.4× | 1.3× |
| [T3 Code](https://github.com/pingdotgg/t3code) | 5,308 | 2,021 | 1,448 | **1,292** | 4.1× | 1.6× |
| [VS Code](https://github.com/microsoft/vscode) | 6,411 | 2,392 | 1,581 | **1,555** | 4.1× | 1.5× |
| [Next.js](https://github.com/vercel/next.js) | 955 | 399 | **227** | 238 | 4.0× | 1.7× |
| [Vue](https://github.com/vuejs/core) | 459 | 183 | 160 | **127** | 3.6× | 1.4× |
| [shadcn/ui](https://github.com/shadcn-ui/ui) | 1,437 | 609 | 455 | **436** | 3.3× | 1.4× |
| [NestJS](https://github.com/nestjs/nest) | 483 | 207 | 161 | **151** | 3.2× | 1.4× |
| [Playwright](https://github.com/microsoft/playwright) | 364 | 159 | 130 | **123** | 3.0× | 1.3× |
| [Vite](https://github.com/vitejs/vite) | 162 | 71 | 65 | **55** | 2.9× | 1.3× |

<sub>Milliseconds for a full type check on all cores. The fastest is bold.</sub><br>
<sub>Apple M5, 32 GB. tsc 7.1.2, tsrs 7.1.0.</sub>

[See all results](BENCHMARKS.md)

## Get started

```bash
npm install @codeappsh/tswift
npx tswift
```

Works like `tsc --noEmit`, with the same `tsconfig.json`.

<sub>Runs on Macs with Apple silicon and macOS 26 or later.</sub>

## Fully native for Mac apps

Add TSwift to your Mac app or code editor as a Swift package for completions, auto-imports and live errors. It runs without Node or a
language server.

```swift
import TSwift
import TypeScriptLibrary

let session = ProjectSession(path: folder)
session?.setText(text, of: file)
let suggestions = session?.completions(in: file, at: cursor)
let problems = session?.problems(in: file)
```

[See editor guide](docs/editor.md)

## More

[Benchmarks](BENCHMARKS.md) · [Editor guide](docs/editor.md) · [Working on TSwift](docs/development.md)

Apache 2.0. Not affiliated with Microsoft. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
