# Benchmarks

Type checking 22 open source projects with tswift, Microsoft's `tsc` and `tsrs`. One build of each tool, one Mac, one day.
Bold is the best in its row.

**In short:** tswift is faster than `tsc` on all 21 projects that are checked in full. Against `tsrs` it is mixed: ahead on most with all threads, behind
on most with one thread, and behind `tsrs --fast` on most. It needs more memory than `tsrs` on nearly all.

## Conditions

- 2026-12-28, MacBook with Apple M5 (4 fast and 6 slow cores) and 32 GB, macOS 27.0.1, on power, nothing else of note running.
- tswift at commit `01da21f`, built with Swift 6.4.4 in release mode. `tsc` 7.1.2 and `tsrs` 7.1.0, both from npm.
- Time is that of the whole process, as a median of 5 runs. The tools take turns. Memory is the peak footprint that macOS reports, also a median.
- The runs on all threads and those on one thread were two sessions, an hour apart. A session that other programs disturbed was left out.
- Files were read before, so they come from memory and not from the disk.
- `tsrs --fast` turns on modes that, in its own words, "may differ from pinned TypeScript behavior".
- tswift's compiler was tuned with recordings of some projects, but the first five projects here are not among them.

## First check, all threads

Nothing is kept from an earlier run. Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 2,817 | 1,333 | 801 | **747** |
| Angular | 999 | 403 | **280** | 350 |
| Solid | 1,796 | 532 | 472 | **445** |
| Svelte | 263 | 134 | **115** | 159 |
| Playwright | 414 | 176 | **136** | **136** |
| T3 Code, server | 7,271 | 2,804 | **2,128** | 2,230 |
| T3 Code, web | 4,346 | 1,753 | 1,881 | **1,713** |
| shadcn/ui, v4 site | 2,259 | 978 | **709** | 774 |
| Cal.com, web | 2,199 | 891 | **772** | 868 |
| Next.js, next | 1,328 | 591 | **295** | 475 |
| Drizzle ORM | 713 | 260 | **193** | 242 |
| Prisma, CLI | 374 | 148 | **112** | 135 |
| Zod | 709 | 260 | **159** | 181 |
| Excalidraw ¹ | 136 | **64** | 67 | 80 |
| Vite | 212 | 83 | 73 | **68** |
| Vue core | 552 | 188 | **168** | 193 |
| Hono | 147 | 67 | 58 | **52** |
| NestJS | 739 | 312 | **220** | 312 |
| tRPC, server | 159 | **70** | 73 | 76 |
| TanStack Query, React | 239 | 107 | **94** | 108 |
| TanStack Router, React | 249 | 99 | **80** | 102 |
| TanStack Start, React | 57 | **31** | 32 | 37 |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.71× | 21 | 0 | 0 | 0.55× |
| tsrs | 1.12× | 12 | 6 | 3 | 1.21× |
| tsrs --fast | 0.89× | 5 | 1 | 15 | 1.11× |

Averages are geometric and leave out ¹. Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,986 | 1,098 | **1,017** | 1,319 |
| Angular | 1,174 | **480** | 508 | 659 |
| Solid | 1,125 | **408** | 450 | 624 |
| Svelte | 269 | **140** | 153 | 160 |
| Playwright | 593 | **292** | 343 | 315 |
| T3 Code, server | 5,289 | **2,184** | 2,533 | 2,507 |
| T3 Code, web | 2,936 | **1,272** | 1,848 | 1,935 |
| shadcn/ui, v4 site | 1,587 | **796** | 908 | 944 |
| Cal.com, web | 1,836 | **891** | 1,136 | 1,178 |
| Next.js, next | 1,080 | **492** | 521 | 564 |
| Drizzle ORM | 723 | **337** | 380 | 407 |
| Prisma, CLI | 368 | **165** | 185 | 211 |
| Zod | 687 | **269** | 347 | 395 |
| Excalidraw ¹ | 263 | 141 | 143 | **121** |
| Vite | 233 | 110 | 119 | **102** |
| Vue core | 513 | **219** | 247 | 285 |
| Hono | 170 | **90** | 93 | 100 |
| NestJS | 741 | 357 | **352** | 511 |
| tRPC, server | 210 | 103 | **96** | 112 |
| TanStack Query, React | 281 | 137 | **127** | 162 |
| TanStack Router, React | 278 | 145 | **139** | 162 |
| TanStack Start, React | 122 | 71 | 64 | **61** |

## The same check again, nothing changed

`tsc` and `tsrs` with `--incremental`, tswift with its cache. tswift only has to see that nothing changed and shows
what it found before. This says nothing about a check after an edit. Milliseconds:

| Project | tsc | tsrs | tswift |
| --- | ---: | ---: | ---: |
| Effect | 475 | 215 | **10** |
| Angular | 330 | 130 | **10** |
| Solid | 245 | 85 | **9** |
| Svelte | 149 | 89 | **9** |
| Playwright | 122 | 50 | **7** |
| T3 Code, server | 541 | 200 | **14** |
| T3 Code, web | 607 | 238 | **19** |
| shadcn/ui, v4 site | 808 | 334 | **23** |
| Cal.com, web | 711 | 287 | **20** |
| Next.js, next | 265 | 125 | **12** |
| Drizzle ORM | 139 | 61 | **10** |
| Prisma, CLI | 133 | 49 | **9** |
| Zod | 85 | 36 | **8** |
| Excalidraw ¹ | 183 | 83 | **52** |
| Vite | 47 | 31 | **7** |
| Vue core | 98 | 35 | **6** |
| Hono | 47 | 26 | **6** |
| NestJS | 196 | 93 | **11** |
| tRPC, server | 91 | 41 | **8** |
| TanStack Query, React | 97 | 43 | **9** |
| TanStack Router, React | 127 | 52 | **10** |
| TanStack Start, React | 78 | 35 | **8** |

## First check, one thread

Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 6,159 | 2,868 | 2,874 | **2,324** |
| Angular | 2,578 | 1,218 | **1,163** | 1,233 |
| Solid | 4,122 | 1,269 | **1,169** | 1,212 |
| Svelte | 568 | 311 | **309** | 338 |
| Playwright | 926 | **431** | 435 | **431** |
| T3 Code, server | 10,135 | 4,258 | **4,054** | 4,230 |
| T3 Code, web | 6,421 | 2,823 | **2,813** | 3,041 |
| shadcn/ui, v4 site | 3,856 | 1,744 | 1,683 | **1,561** |
| Cal.com, web | 3,157 | 1,428 | **1,395** | 1,477 |
| Next.js, next | 2,085 | 946 | **932** | 995 |
| Drizzle ORM | 705 | **324** | 326 | 341 |
| Prisma, CLI | 566 | 261 | **259** | 280 |
| Zod | 1,025 | **389** | **389** | 419 |
| Excalidraw ¹ | 278 | **160** | 161 | 171 |
| Vite | 365 | **148** | 150 | 156 |
| Vue core | 1,160 | 484 | **448** | 647 |
| Hono | 184 | **91** | **91** | 100 |
| NestJS | 962 | 440 | **435** | 466 |
| tRPC, server | 272 | **139** | 144 | 153 |
| TanStack Query, React | 381 | 176 | **175** | 189 |
| TanStack Router, React | 425 | 198 | **190** | 212 |
| TanStack Start, React | 127 | **66** | **66** | **66** |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.14× | 21 | 0 | 0 | 0.52× |
| tsrs | 0.96× | 3 | 4 | 14 | 1.18× |
| tsrs --fast | 0.95× | 2 | 2 | 17 | 1.27× |

Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,359 | 996 | **824** | 1,207 |
| Angular | 1,026 | 414 | **409** | 555 |
| Solid | 992 | 320 | **298** | 522 |
| Svelte | 219 | 107 | **100** | 121 |
| Playwright | 459 | 219 | **210** | 237 |
| T3 Code, server | 3,199 | 1,269 | **1,198** | 1,687 |
| T3 Code, web | 1,935 | 848 | **817** | 1,057 |
| shadcn/ui, v4 site | 1,287 | 648 | **618** | 708 |
| Cal.com, web | 1,263 | 611 | **550** | 694 |
| Next.js, next | 885 | 397 | **393** | 472 |
| Drizzle ORM | 384 | 187 | **178** | 204 |
| Prisma, CLI | 304 | 131 | **123** | 154 |
| Zod | 538 | 198 | **192** | 284 |
| Excalidraw ¹ | 238 | 132 | 124 | **120** |
| Vite | 228 | **97** | **97** | 122 |
| Vue core | 450 | 181 | **173** | 234 |
| Hono | 125 | 60 | **56** | 69 |
| NestJS | 492 | 243 | **235** | 264 |
| tRPC, server | 169 | 81 | **73** | 88 |
| TanStack Query, React | 239 | 108 | **97** | 124 |
| TanStack Router, React | 249 | 123 | **109** | 127 |
| TanStack Start, React | 113 | 63 | **51** | 54 |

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
