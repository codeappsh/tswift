# Benchmarks

Type checking 22 open source projects with tswift, Microsoft's `tsc` and `tsrs`. One build of each tool, one Mac, one day.
Bold is the best in its row.

**In short:** tswift is faster than `tsc` on all 21 projects that are checked in full. Against `tsrs` it is mixed: ahead on most with all threads, behind
on most with one thread, and behind `tsrs --fast` on most. It needs more memory than `tsrs` on nearly all.

## Conditions

- 28 December 2026, MacBook with Apple M5 (4 fast and 6 slow cores) and 32 GB, macOS 27.0.1, on power, nothing else of note running.
- tswift at commit `4b4a94e`, built with Swift 6.4.4 in release mode. `tsc` 7.1.2 and `tsrs` 7.1.0, both from npm.
- Time is that of the whole process, as a median of 5 runs. The tools take turns. Memory is the peak footprint that macOS reports, also a median.
- The runs on all threads and those on one thread were two sessions, an hour apart. On all threads, each run was followed by a pause of
  twice its length: without that the chip gets warm and slows down all three tools by up to 40%. A session where that happened was left out.
- Files were read before, so they come from memory and not from the disk.
- `tsrs --fast` turns on modes that, in its own words, "may differ from pinned TypeScript behavior".
- tswift's compiler was tuned with recordings of some projects, but the first five projects here are not among them.

## First check, all threads

Nothing is kept from an earlier run. Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 2,895 | 1,278 | 818 | **742** |
| Angular | 926 | 372 | **281** | 344 |
| Solid | 1,653 | 484 | 450 | **427** |
| Svelte | 255 | 137 | **124** | 169 |
| Playwright | 384 | 165 | 144 | **139** |
| T3 Code, server | 5,924 | 2,208 | **1,634** | 1,763 |
| T3 Code, web | 3,327 | 1,210 | 1,222 | **1,165** |
| shadcn/ui, v4 site | 1,493 | 632 | **477** | 500 |
| Cal.com, web | 1,492 | 605 | **542** | 593 |
| Next.js, next | 990 | 409 | **240** | 343 |
| Drizzle ORM | 495 | 194 | **151** | 187 |
| Prisma, CLI | 256 | 111 | **96** | 107 |
| Zod | 507 | 181 | **130** | 143 |
| Excalidraw ¹ | 106 | **55** | 60 | 72 |
| Vite | 172 | 73 | 68 | **63** |
| Vue core | 483 | 192 | **165** | 192 |
| Hono | 120 | 59 | **48** | 50 |
| NestJS | 498 | 213 | **166** | 233 |
| tRPC, server | 127 | **61** | 62 | 67 |
| TanStack Query, React | 180 | 83 | **78** | 90 |
| TanStack Router, React | 184 | 78 | **73** | 86 |
| TanStack Start, React | 53 | **29** | **29** | 37 |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.55× | 21 | 0 | 0 | 0.52× |
| tsrs | 1.07× | 13 | 2 | 6 | 1.14× |
| tsrs --fast | 0.90× | 5 | 0 | 16 | 1.05× |

Averages are geometric and leave out ¹. Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,673 | 1,099 | **1,017** | 1,273 |
| Angular | 1,173 | **481** | 509 | 631 |
| Solid | 1,125 | **407** | 452 | 591 |
| Svelte | 269 | **140** | 153 | 151 |
| Playwright | 614 | **292** | 349 | 298 |
| T3 Code, server | 5,295 | **2,175** | 2,536 | 2,398 |
| T3 Code, web | 2,938 | **1,272** | 1,851 | 1,816 |
| shadcn/ui, v4 site | 1,547 | **798** | 905 | 844 |
| Cal.com, web | 1,853 | **893** | 1,137 | 1,070 |
| Next.js, next | 1,056 | **490** | 522 | 533 |
| Drizzle ORM | 717 | **336** | 378 | 391 |
| Prisma, CLI | 368 | **165** | 185 | 197 |
| Zod | 681 | **268** | 348 | 366 |
| Excalidraw ¹ | 258 | 141 | 143 | **116** |
| Vite | 233 | 109 | 119 | **95** |
| Vue core | 499 | **220** | 248 | 270 |
| Hono | 169 | 90 | **86** | 97 |
| NestJS | 711 | 358 | **352** | 477 |
| tRPC, server | 198 | 103 | **96** | 107 |
| TanStack Query, React | 281 | 137 | **127** | 150 |
| TanStack Router, React | 295 | 145 | **139** | 153 |
| TanStack Start, React | 122 | 71 | 64 | **60** |

## The same check again, nothing changed

`tsc` and `tsrs` with `--incremental`, tswift with its cache. tswift only has to see that nothing changed and shows
what it found before. This says nothing about a check after an edit. Milliseconds:

| Project | tsc | tsrs | tswift |
| --- | ---: | ---: | ---: |
| Effect | 638 | 274 | **20** |
| Angular | 352 | 147 | **22** |
| Solid | 261 | 106 | **21** |
| Svelte | 210 | 110 | **21** |
| Playwright | 142 | 67 | **15** |
| T3 Code, server | 485 | 180 | **24** |
| T3 Code, web | 482 | 203 | **29** |
| shadcn/ui, v4 site | 602 | 267 | **36** |
| Cal.com, web | 546 | 241 | **32** |
| Next.js, next | 233 | 118 | **21** |
| Drizzle ORM | 126 | 69 | **15** |
| Prisma, CLI | 122 | 56 | **15** |
| Zod | 81 | 47 | **13** |
| Excalidraw ¹ | 156 | 81 | **61** |
| Vite | 49 | 35 | **10** |
| Vue core | 105 | 54 | **14** |
| Hono | 51 | 32 | **9** |
| NestJS | 175 | 91 | **17** |
| tRPC, server | 83 | 50 | **14** |
| TanStack Query, React | 91 | 52 | **14** |
| TanStack Router, React | 114 | 60 | **17** |
| TanStack Start, React | 72 | 38 | **11** |

## First check, one thread

Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 6,230 | 2,837 | 2,789 | **2,327** |
| Angular | 2,458 | 1,121 | **1,116** | 1,122 |
| Solid | 3,989 | 1,222 | 1,210 | **1,167** |
| Svelte | 564 | 304 | **297** | 337 |
| Playwright | 846 | 403 | 404 | **401** |
| T3 Code, server | 9,168 | 4,062 | **3,936** | 4,302 |
| T3 Code, web | 5,798 | 2,656 | 2,626 | **2,537** |
| shadcn/ui, v4 site | 3,523 | 1,573 | 1,540 | **1,457** |
| Cal.com, web | 3,090 | 1,473 | **1,430** | 1,485 |
| Next.js, next | 2,092 | 941 | **923** | 985 |
| Drizzle ORM | 717 | **331** | 337 | 355 |
| Prisma, CLI | 580 | 268 | **259** | 277 |
| Zod | 1,047 | 398 | **383** | 407 |
| Excalidraw ¹ | 283 | 159 | **157** | 166 |
| Vite | 378 | 155 | **151** | 164 |
| Vue core | 1,179 | 481 | **447** | 641 |
| Hono | 181 | **92** | **92** | 101 |
| NestJS | 935 | 449 | **442** | 500 |
| tRPC, server | 267 | **136** | 139 | 150 |
| TanStack Query, React | 386 | 180 | **178** | 199 |
| TanStack Router, React | 418 | **193** | 194 | 216 |
| TanStack Start, React | 132 | **70** | **70** | 72 |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.12× | 21 | 0 | 0 | 0.50× |
| tsrs | 0.96× | 4 | 4 | 13 | 1.12× |
| tsrs --fast | 0.95× | 4 | 2 | 15 | 1.20× |

Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,393 | 996 | **823** | 1,176 |
| Angular | 1,088 | 414 | **409** | 532 |
| Solid | 978 | 320 | **298** | 495 |
| Svelte | 212 | 107 | **100** | 116 |
| Playwright | 463 | 219 | **210** | 226 |
| T3 Code, server | 3,007 | 1,268 | **1,197** | 1,608 |
| T3 Code, web | 1,915 | 848 | **816** | 986 |
| shadcn/ui, v4 site | 1,287 | 648 | **618** | 633 |
| Cal.com, web | 1,270 | 611 | **549** | 644 |
| Next.js, next | 844 | 397 | **392** | 452 |
| Drizzle ORM | 385 | 187 | **178** | 194 |
| Prisma, CLI | 302 | 131 | **123** | 145 |
| Zod | 533 | 198 | **192** | 264 |
| Excalidraw ¹ | 238 | 132 | 124 | **115** |
| Vite | 224 | **97** | **97** | 114 |
| Vue core | 457 | 181 | **173** | 223 |
| Hono | 126 | 60 | **56** | 67 |
| NestJS | 488 | 243 | **235** | 252 |
| tRPC, server | 165 | 81 | **73** | 84 |
| TanStack Query, React | 236 | 108 | **97** | 118 |
| TanStack Router, React | 249 | 123 | **109** | 122 |
| TanStack Start, React | 114 | 63 | **51** | 53 |

## What changed since the first measurement

An earlier version of this file measured commit `01da21f` the same day, without those pauses. Its times cannot be compared with those above,
so both builds were run in turn on ten of the projects: the speed is the same (0.1% apart on average). Memory of tswift, compared with that build,
over the 21 projects:

| | Before | Now |
| --- | ---: | ---: |
| Compared with itself, all threads | 1.00× | 0.94× |
| Compared with itself, one thread | 1.00× | 0.95× |
| Compared with `tsrs`, all threads | 1.21× | 1.14× |
| Compared with `tsrs`, one thread | 1.18× | 1.12× |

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

- ¹ Its configuration has an option that TypeScript 7 removed. All three tools report that and stop, so this only measures loading.
- *Own configuration:* Angular, Solid and Svelte are split into many small projects. Here one `tsconfig.json` with all of
  their files is used.
- Errors are what tswift reports. Most come from packages of the same repository that were not built, or from that own configuration.
  The other tools report the same number, except on Angular: `tsc` reports 986 with all threads and 984 with one, like tswift.
