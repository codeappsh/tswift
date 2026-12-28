# Benchmarks

Type checking 23 open source projects with tswift, Microsoft's `tsc` and `tsrs`. One build of each tool, one Mac, one day.
Bold is the best in its row.

**In short:** tswift is faster than `tsc` on all 22 projects that are checked in full. Against `tsrs` it is mixed: ahead on most with all threads, about
even with one thread, and behind `tsrs --fast` on most. It needs more memory than `tsrs` on nearly all.
On VS Code, the largest, it is 7% behind `tsrs` on all threads and on one, with 48% more memory.

## Conditions

- 28 December 2026, MacBook with Apple M5 (4 fast and 6 slow cores) and 32 GB, macOS 27.0.1, on power, nothing else of note running.
- tswift at commit `bd4ee55`, built with Swift 6.4.4 in release mode. `tsc` 7.1.2 and `tsrs` 7.1.0, both from npm.
- Time is that of the whole process, as a median of 5 runs. The tools take turns. Memory is the peak footprint that macOS reports, also a median.
- The runs on all threads and those on one thread were two sessions, one after the other. On all threads, each run was followed by a pause of
  twice its length: without that the chip gets warm and slows down all three tools by up to 40%. A session where that happened was left out.
- VS Code was added later the same day, with the same builds and settings, in a session of its own.
- Files were read before, so they come from memory and not from the disk.
- `tsrs --fast` turns on modes that, in its own words, "may differ from pinned TypeScript behavior".
- tswift's compiler was tuned with recordings of some projects, but VS Code and the first five projects here are not among them.

## First check, all threads

Nothing is kept from an earlier run. Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 2,624 | 1,239 | 751 | **654** |
| Angular | 889 | 360 | **265** | 317 |
| Solid | 1,534 | 464 | 411 | **401** |
| Svelte | 243 | 135 | **121** | 131 |
| Playwright | 363 | 159 | 130 | **129** |
| T3 Code, server | 5,435 | 2,066 | **1,475** | 1,631 |
| T3 Code, web | 2,845 | 1,153 | 1,176 | **1,092** |
| shadcn/ui, v4 site | 1,455 | 612 | **459** | 467 |
| Cal.com, web | 1,451 | 583 | **541** | 545 |
| Next.js, next | 954 | 396 | **237** | 323 |
| Drizzle ORM | 460 | 179 | **138** | 175 |
| Prisma, CLI | 251 | 108 | **92** | 104 |
| Zod | 492 | 175 | **125** | 138 |
| Excalidraw ¹ | 106 | **55** | 56 | 60 |
| Vite | 164 | 72 | 65 | **61** |
| Vue core | 467 | 189 | **160** | 190 |
| Hono | 115 | 58 | 48 | **46** |
| NestJS | 480 | 209 | **164** | 223 |
| tRPC, server | 120 | **59** | 61 | 64 |
| TanStack Query, React | 172 | 82 | **74** | 82 |
| TanStack Router, React | 183 | 78 | **73** | 79 |
| TanStack Start, React | 53 | **29** | **29** | 30 |
| VS Code | 6,658 | 2,482 | **1,692** | 2,657 |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.61× | 22 | 0 | 0 | 0.52× |
| tsrs | 1.11× | 14 | 4 | 4 | 1.15× |
| tsrs --fast | 0.91× | 4 | 4 | 14 | 1.07× |

Averages are geometric and leave out ¹. Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,887 | 1,098 | **1,018** | 1,232 |
| Angular | 1,164 | **479** | 505 | 632 |
| Solid | 1,122 | **414** | 449 | 588 |
| Svelte | 269 | **139** | 153 | 151 |
| Playwright | 601 | **292** | 342 | 299 |
| T3 Code, server | 5,273 | **2,170** | 2,540 | 2,395 |
| T3 Code, web | 2,966 | **1,287** | 1,852 | 1,818 |
| shadcn/ui, v4 site | 1,554 | **798** | 909 | 845 |
| Cal.com, web | 1,836 | **890** | 1,139 | 1,081 |
| Next.js, next | 1,060 | **491** | 522 | 542 |
| Drizzle ORM | 708 | **338** | 371 | 391 |
| Prisma, CLI | 370 | **165** | 185 | 198 |
| Zod | 666 | **269** | 346 | 364 |
| Excalidraw ¹ | 259 | 141 | 143 | **116** |
| Vite | 237 | 109 | 119 | **94** |
| Vue core | 511 | **219** | 247 | 270 |
| Hono | 171 | 90 | **86** | 99 |
| NestJS | 709 | 357 | **353** | 486 |
| tRPC, server | 198 | 103 | **96** | 104 |
| TanStack Query, React | 287 | 137 | **127** | 145 |
| TanStack Router, React | 283 | 145 | **139** | 155 |
| TanStack Start, React | 123 | 71 | 64 | **59** |
| VS Code | 7,506 | **2,703** | 2,802 | 4,013 |

## The same check again, nothing changed

`tsc` and `tsrs` with `--incremental`, tswift with its cache. tswift only has to see that nothing changed and shows
what it found before. This says nothing about a check after an edit. Milliseconds:

| Project | tsc | tsrs | tswift |
| --- | ---: | ---: | ---: |
| Effect | 453 | 218 | **24** |
| Angular | 325 | 143 | **22** |
| Solid | 258 | 103 | **21** |
| Svelte | 158 | 100 | **21** |
| Playwright | 140 | 67 | **14** |
| T3 Code, server | 460 | 173 | **24** |
| T3 Code, web | 467 | 198 | **30** |
| shadcn/ui, v4 site | 588 | 265 | **34** |
| Cal.com, web | 547 | 235 | **31** |
| Next.js, next | 235 | 109 | **20** |
| Drizzle ORM | 123 | 68 | **18** |
| Prisma, CLI | 119 | 57 | **15** |
| Zod | 84 | 47 | **13** |
| Excalidraw ¹ | 159 | 79 | **58** |
| Vite | 54 | 37 | **10** |
| Vue core | 104 | 54 | **14** |
| Hono | 52 | 32 | **9** |
| NestJS | 173 | 91 | **20** |
| tRPC, server | 86 | 52 | **14** |
| TanStack Query, React | 87 | 50 | **14** |
| TanStack Router, React | 115 | 60 | **16** |
| TanStack Start, React | 68 | 35 | **9** |
| VS Code | 1,502 | 453 | **29** |

## First check, one thread

Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 5,477 | 2,754 | 2,754 | **2,098** |
| Angular | 2,288 | 1,106 | **1,072** | 1,073 |
| Solid | 3,542 | 1,113 | 1,080 | **1,073** |
| Svelte | 517 | 292 | **291** | 312 |
| Playwright | 808 | **400** | 404 | **400** |
| T3 Code, server | 8,502 | 3,948 | **3,745** | 3,833 |
| T3 Code, web | 5,522 | 2,495 | **2,467** | 2,536 |
| shadcn/ui, v4 site | 3,276 | 1,476 | 1,458 | **1,375** |
| Cal.com, web | 2,878 | **1,359** | 1,364 | 1,377 |
| Next.js, next | 1,898 | 869 | **865** | 918 |
| Drizzle ORM | 656 | 321 | **320** | 335 |
| Prisma, CLI | 529 | 261 | **258** | 276 |
| Zod | 919 | 368 | **364** | 386 |
| Excalidraw ¹ | 276 | **168** | 170 | **168** |
| Vite | 341 | **153** | **153** | 157 |
| Vue core | 1,049 | 447 | **419** | 578 |
| Hono | 184 | 106 | **105** | 108 |
| NestJS | 843 | 430 | **414** | 424 |
| tRPC, server | 256 | 144 | **142** | 148 |
| TanStack Query, React | 361 | **182** | **182** | 185 |
| TanStack Router, React | 394 | 196 | **189** | 195 |
| TanStack Start, React | 131 | 80 | 78 | **76** |
| VS Code | 17,797 | 8,159 | **8,025** | 8,769 |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.07× | 22 | 0 | 0 | 0.49× |
| tsrs | 0.99× | 5 | 10 | 7 | 1.12× |
| tsrs --fast | 0.97× | 2 | 11 | 9 | 1.20× |

Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,668 | 996 | **824** | 1,097 |
| Angular | 1,118 | 414 | **409** | 532 |
| Solid | 947 | 320 | **298** | 494 |
| Svelte | 215 | 107 | **100** | 116 |
| Playwright | 461 | 219 | **210** | 226 |
| T3 Code, server | 3,078 | 1,273 | **1,199** | 1,606 |
| T3 Code, web | 1,925 | 848 | **815** | 985 |
| shadcn/ui, v4 site | 1,306 | 648 | **618** | 634 |
| Cal.com, web | 1,252 | 611 | **549** | 642 |
| Next.js, next | 902 | 397 | **392** | 452 |
| Drizzle ORM | 384 | 187 | **178** | 194 |
| Prisma, CLI | 309 | 131 | **123** | 144 |
| Zod | 535 | 199 | **192** | 264 |
| Excalidraw ¹ | 238 | 132 | 124 | **115** |
| Vite | 224 | **97** | **97** | 113 |
| Vue core | 460 | 181 | **173** | 223 |
| Hono | 125 | 60 | **56** | 64 |
| NestJS | 493 | 243 | **235** | 252 |
| tRPC, server | 168 | 81 | **73** | 81 |
| TanStack Query, React | 231 | 108 | **97** | 114 |
| TanStack Router, React | 250 | 123 | **109** | 121 |
| TanStack Start, React | 113 | 63 | **51** | 53 |
| VS Code | 7,055 | 2,426 | **2,398** | 3,610 |

## What changed since the first measurement

An earlier version of this file measured commit `01da21f` the same day, without those pauses. Its times cannot be compared with those above,
so both builds were run in turn on ten of the projects: this one is 3% faster on average, between 0 and 7%. Svelte was not one of them, and gained
the most, as finding its files now happens on several threads. Memory of tswift, compared with that build, over the 21 projects that both have:

| | Before | Now |
| --- | ---: | ---: |
| Compared with itself, all threads | 1.00× | 0.94× |
| Compared with itself, one thread | 1.00× | 0.94× |
| Compared with `tsrs`, all threads | 1.21× | 1.14× |
| Compared with `tsrs`, one thread | 1.18× | 1.11× |

## Projects

| Project | Repository and commit | Folder, configuration | Files | Lines | Errors |
| --- | --- | --- | ---: | ---: | ---: |
| Effect | Effect-TS/effect `7c0143158` | root, tsconfig.tests.json | 4,211 | 1,631,170 | 0 |
| Angular | angular/angular `70ea353a4` | root, own, see below | 5,523 | 1,220,680 | 984 |
| Solid | solidjs/solid `ff9550bbb` | root, own, see below | 3,256 | 878,482 | 690 |
| Svelte | sveltejs/svelte `3e8a77309` | root, own, see below | 918 | 319,945 | 68 |
| Playwright | microsoft/playwright `854ed0177` | root, tsconfig.json | 1,542 | 564,759 | 13 |
| T3 Code, server | pingdotgg/t3code `c2d370b45` | apps/server, tsconfig.json | 4,333 | 2,098,455 | 0 |
| T3 Code, web | pingdotgg/t3code `c2d370b45` | apps/web, tsconfig.json | 7,103 | 1,710,504 | 2 |
| shadcn/ui, v4 site | shadcn-ui/ui `7d685c2bd` | apps/v4, tsconfig.json | 11,114 | 1,209,163 | 4,361 |
| Cal.com, web | calcom/cal.com `f54cedca2` | apps/web, tsconfig.json | 10,351 | 1,195,223 | 2,823 |
| Next.js, next | vercel/next.js `2f56cc5ab` | packages/next, tsconfig.json | 3,008 | 771,429 | 6 |
| Drizzle ORM | drizzle-team/drizzle-orm `3bcb6a27e` | drizzle-orm, tsconfig.json | 1,659 | 280,300 | 10 |
| Prisma, CLI | prisma/prisma `8fe5cb86a` | packages/1-framework/3-tooling/cli, tsconfig.json | 1,077 | 281,595 | 2,369 |
| Zod | colinhacks/zod `43ef1883d` | packages/zod, tsconfig.json | 637 | 240,663 | 15 |
| Excalidraw | excalidraw/excalidraw `65d0ecd90` | root, tsconfig.json | 1,632 | 498,341 | 1 |
| Vite | vitejs/vite `744c1c3c6` | packages/vite, tsconfig.json | 294 | 162,227 | 1 |
| Vue core | vuejs/core `2f58b1377` | root, tsconfig.json | 845 | 408,928 | 4 |
| Hono | honojs/hono `e5918fd32` | root, tsconfig.build.json | 331 | 141,852 | 0 |
| NestJS | nestjs/nest `ae947f4d2` | root, tsconfig.json | 3,060 | 371,684 | 24 |
| tRPC, server | trpc/trpc `cc244082d` | packages/server, tsconfig.json | 1,001 | 234,378 | 0 |
| TanStack Query, React | TanStack/query `ece0b548e` | packages/react-query, tsconfig.json | 704 | 319,196 | 0 |
| TanStack Router, React | TanStack/router `7e9e87caa` | packages/react-router, tsconfig.json | 981 | 353,688 | 1,964 |
| TanStack Start, React | TanStack/router `7e9e87caa` | packages/react-start, tsconfig.json | 706 | 263,780 | 30 |
| VS Code | microsoft/vscode `de0d409b5` | src, tsconfig.json | 12,869 | 5,160,715 | 19 |

- ¹ Its configuration has an option that TypeScript 7 removed. All three tools report that and stop, so this only measures loading.
- *Own configuration:* Angular, Solid and Svelte are split into many small projects. Here one `tsconfig.json` with all of
  their files is used.
- Errors are what tswift reports. Most come from packages of the same repository that were not built, or from that own configuration.
  The other tools report the same number, except on Angular: `tsc` reports 986 with all threads and 984 with one, like tswift.
