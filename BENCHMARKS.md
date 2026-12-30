# Benchmarks

Type checking 22 open source projects on all cores, without anything kept from an earlier run. Sorted by speed compared with `tsc`.
The best in each row is bold.

## Time

Milliseconds, lower is better:

| Project | tsc | tsrs | tsrs `--fast` | TSwift | vs. tsc | vs. tsrs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Effect | 2,551 | 1,211 | 737 | **533** | 4.8× | 2.3× |
| Solid | 1,533 | 458 | 407 | **345** | 4.4× | 1.3× |
| T3 Code, server | 5,308 | 2,021 | 1,448 | **1,292** | 4.1× | 1.6× |
| VS Code | 6,411 | 2,392 | 1,581 | **1,555** | 4.1× | 1.5× |
| Next.js, next | 955 | 399 | **227** | 238 | 4.0× | 1.7× |
| Zod | 490 | 170 | **123** | 125 | 3.9× | 1.4× |
| Vue core | 459 | 183 | 160 | **127** | 3.6× | 1.4× |
| Sentry | 4,726 | 1,810 | **1,316** | 1,352 | 3.5× | 1.3× |
| Angular | 886 | 356 | 267 | **264** | 3.4× | 1.3× |
| shadcn/ui, v4 site | 1,437 | 609 | 455 | **436** | 3.3× | 1.4× |
| NestJS | 483 | 207 | 161 | **151** | 3.2× | 1.4× |
| Playwright | 364 | 159 | 130 | **123** | 3.0× | 1.3× |
| Supabase, Studio | 2,486 | 1,022 | **741** | 834 | 3.0× | 1.2× |
| Vite | 162 | 71 | 65 | **55** | 2.9× | 1.3× |
| Cal.com, web | 1,437 | 584 | **527** | 542 | 2.7× | 1.1× |
| Drizzle ORM | 449 | 179 | **140** | 167 | 2.7× | 1.1× |
| T3 Code, web | 2,843 | 1,152 | 1,147 | **1,081** | 2.6× | 1.1× |
| Hono | 116 | 58 | 47 | **46** | 2.5× | 1.2× |
| TanStack Router, React | 175 | 77 | **70** | 72 | 2.4× | 1.1× |
| Prisma, CLI | 251 | 108 | **89** | 104 | 2.4× | 1.0× |
| TanStack Query, React | 172 | 81 | **75** | 77 | 2.2× | 1.0× |
| Svelte | 254 | 133 | **119** | 126 | 2.0× | 1.1× |

- TSwift was slower than `tsrs` on tRPC (64 against 58 ms) and TanStack Start (33 against 29 ms), which are not in the table.
- `tsrs --fast` turns on modes that, in its own words, "may differ from pinned TypeScript behavior".
- On one thread, TSwift takes about as long as `tsrs`, and `tsc` takes 2.2 times as long.
- Checking VS Code again with no changes takes `tsc` 1,423, `tsrs` 438 and TSwift 31 ms.

## Memory

Peak in MB, lower is better:

| Project | tsc | tsrs | tsrs `--fast` | TSwift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,821 | 1,098 | **1,017** | 1,288 |
| Solid | 1,116 | **410** | 458 | 557 |
| T3 Code, server | 5,306 | **2,167** | 2,544 | 2,795 |
| VS Code | 7,364 | **2,706** | 2,818 | 3,429 |
| Next.js, next | 1,086 | **492** | 525 | 609 |
| Zod | 689 | **269** | 345 | 382 |
| Vue core | 513 | **220** | 247 | 294 |
| Sentry | 3,812 | **1,543** | 1,840 | 2,675 |
| Angular | 1,180 | **480** | 513 | 610 |
| shadcn/ui, v4 site | 1,500 | **797** | 913 | 947 |
| NestJS | 733 | 357 | 352 | **285** |
| Playwright | 618 | **291** | 344 | 345 |
| Supabase, Studio | 2,567 | **1,130** | 1,255 | 1,648 |
| Vite | 226 | **109** | 119 | 130 |
| Cal.com, web | 1,840 | **891** | 1,137 | 1,277 |
| Drizzle ORM | 707 | **340** | 384 | 454 |
| T3 Code, web | 2,976 | **1,270** | 1,843 | 2,239 |
| Hono | 172 | 90 | **86** | 108 |
| TanStack Router, React | 278 | 145 | **139** | 168 |
| Prisma, CLI | 366 | **165** | 185 | 229 |
| TanStack Query, React | 280 | 137 | **130** | 159 |
| Svelte | 270 | **140** | 153 | 165 |

## How it was measured

- 29 December 2026, MacBook with Apple M5 (4 fast and 6 slow cores) and 32 GB, macOS 27.0.1.
- TSwift at commit `5d6f490`, built with Swift 6.4.4 in release mode. `tsc` 7.1.2 and `tsrs` 7.1.0 from npm.
- Median of 5 runs of the whole process. The tools take turns, with a pause after each run so that the chip stays cool.
- Sentry and Supabase were measured a day later, when all three tools took about 10% longer. Compare them within a row.
- TSwift's compiler was tuned with recordings of some of these projects, but not of Effect, Angular, Solid, Svelte, Playwright, Sentry
  or Supabase.

In the folder of the project:

```bash
tsc --noEmit --pretty false -p <configuration> --composite false --incremental false
tsrs --noEmit --pretty false -p <configuration> --composite false --incremental false    # and with --fast
tswift check <configuration> <tswift>/Sources/TypeScriptLibrary/Declarations 0 --no-cache
```

Effect and Vue core need a composite project. There `tsc` and `tsrs` run with `--incremental --tsBuildInfoFile <file>` instead of the last two
options, and the file is deleted before each run.

## Projects

| Project | Repository and commit | Folder, configuration | Files | Lines | Errors |
| --- | --- | --- | ---: | ---: | ---: |
| Effect | Effect-TS/effect `7c0143158` | root, tsconfig.tests.json | 4,211 | 1,631,170 | 0 |
| Solid | solidjs/solid `ff9550bbb` | root, own ¹ | 3,256 | 878,482 | 690 |
| T3 Code, server | pingdotgg/t3code `c2d370b45` | apps/server, tsconfig.json | 4,333 | 2,098,455 | 0 |
| VS Code | microsoft/vscode `de0d409b5` | src, tsconfig.json | 12,869 | 5,160,715 | 19 |
| Next.js, next | vercel/next.js `2f56cc5ab` | packages/next, tsconfig.json | 3,008 | 771,429 | 6 |
| Zod | colinhacks/zod `43ef1883d` | packages/zod, tsconfig.json | 637 | 240,663 | 15 |
| Vue core | vuejs/core `2f58b1377` | root, tsconfig.json | 845 | 408,928 | 4 |
| Sentry | getsentry/sentry `f0378e21a` | root, tsconfig.json | 14,483 | 2,275,239 | 0 |
| Angular | angular/angular `70ea353a4` | root, own ¹ | 5,523 | 1,220,680 | 984 |
| shadcn/ui, v4 site | shadcn-ui/ui `7d685c2bd` | apps/v4, tsconfig.json | 11,114 | 1,209,163 | 4,361 |
| NestJS | nestjs/nest `ae947f4d2` | root, tsconfig.json | 3,060 | 371,684 | 24 |
| Playwright | microsoft/playwright `854ed0177` | root, tsconfig.json | 1,542 | 564,759 | 13 |
| Supabase, Studio | supabase/supabase `12afe3999` | apps/studio, tsconfig.json | 12,517 | 1,988,306 | 1 |
| Vite | vitejs/vite `744c1c3c6` | packages/vite, tsconfig.json | 294 | 162,227 | 1 |
| Cal.com, web | calcom/cal.com `f54cedca2` | apps/web, tsconfig.json | 10,351 | 1,195,223 | 2,823 |
| Drizzle ORM | drizzle-team/drizzle-orm `3bcb6a27e` | drizzle-orm, tsconfig.json | 1,659 | 280,300 | 10 |
| T3 Code, web | pingdotgg/t3code `c2d370b45` | apps/web, tsconfig.json | 7,103 | 1,710,504 | 2 |
| Hono | honojs/hono `e5918fd32` | root, tsconfig.build.json | 331 | 141,852 | 0 |
| TanStack Router, React | TanStack/router `7e9e87caa` | packages/react-router, tsconfig.json | 981 | 353,688 | 1,964 |
| Prisma, CLI | prisma/prisma `8fe5cb86a` | packages/1-framework/3-tooling/cli, tsconfig.json | 1,077 | 281,595 | 2,369 |
| TanStack Query, React | TanStack/query `ece0b548e` | packages/react-query, tsconfig.json | 704 | 319,196 | 0 |
| Svelte | sveltejs/svelte `3e8a77309` | root, own ¹ | 918 | 319,945 | 68 |

- ¹ Split into many small projects. One `tsconfig.json` with all of their files is used instead.
- Errors come mostly from packages of the same repository that were not built. All tools report the same number, except on Angular:
  986 with `tsc` and `tsrs`, 989 with `tsrs --fast` and 984 with TSwift. On one thread all report 984.
- Sentry's own packages were built first.
