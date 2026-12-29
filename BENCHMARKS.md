# Benchmarks

Type checking 23 open source projects with tswift, Microsoft's `tsc` and `tsrs`. One build of each tool, one Mac, one day.
Bold is the best in its row.

**In short:** with all threads, tswift is faster than `tsc` on all 22 projects that are checked in full, faster than `tsrs` on 20, and
about even with `tsrs --fast`: ahead on 9, behind on 5 and within 3% on 8. With one thread it is about even with both. It needs more memory than `tsrs`
on most. On VS Code, the largest, it takes 35% less time than `tsrs` and 2% less than `tsrs --fast` on all threads, with 27% more memory.

## Conditions

- 29 December 2026, MacBook with Apple M5 (4 fast and 6 slow cores) and 32 GB, macOS 27.0.1, on power, nothing else of note running.
- tswift at commit `5d6f490`, built with Swift 6.4.4 in release mode. `tsc` 7.1.2 and `tsrs` 7.1.0, both from npm.
- Time is that of the whole process, as a median of 5 runs. The tools take turns. Memory is the peak footprint that macOS reports, also a median.
- The runs on all threads and those on one thread were two sessions, one after the other. On all threads, each run was followed by a pause of
  twice its length: without that the chip gets warm and slows down all three tools by up to 40%.
- Two rows varied too much and were measured again right after, with 9 runs: TanStack Start on all threads and Hono on one. The tools still vary by
  up to 13% on the first, which takes 30 ms.
- Files were read before, so they come from memory and not from the disk.
- `tsrs --fast` turns on modes that, in its own words, "may differ from pinned TypeScript behavior".
- tswift's compiler was tuned with recordings of some of these projects, since this version also of VS Code. The first five are not among them.

## First check, all threads

Nothing is kept from an earlier run. Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 2,551 | 1,211 | 737 | **533** |
| Angular | 886 | 356 | 267 | **264** |
| Solid | 1,533 | 458 | 407 | **345** |
| Svelte | 254 | 133 | **119** | 126 |
| Playwright | 364 | 159 | 130 | **123** |
| T3 Code, server | 5,308 | 2,021 | 1,448 | **1,292** |
| T3 Code, web | 2,843 | 1,152 | 1,147 | **1,081** |
| shadcn/ui, v4 site | 1,437 | 609 | 455 | **436** |
| Cal.com, web | 1,437 | 584 | **527** | 542 |
| Next.js, next | 955 | 399 | **227** | 238 |
| Drizzle ORM | 449 | 179 | **140** | 167 |
| Prisma, CLI | 251 | 108 | **89** | 104 |
| Zod | 490 | 170 | **123** | 125 |
| Excalidraw ¹ | 108 | **55** | 57 | 61 |
| Vite | 162 | 71 | 65 | **55** |
| Vue core | 459 | 183 | 160 | **127** |
| Hono | 116 | 58 | 47 | **46** |
| NestJS | 483 | 207 | 161 | **151** |
| tRPC, server | 120 | **58** | 62 | 64 |
| TanStack Query, React | 172 | 81 | **75** | 77 |
| TanStack Router, React | 175 | 77 | **70** | 72 |
| TanStack Start, React | 52 | 29 | **28** | 33 |
| VS Code | 6,411 | 2,392 | 1,581 | **1,555** |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.96× | 22 | 0 | 0 | 0.56× |
| tsrs | 1.26× | 20 | 0 | 2 | 1.23× |
| tsrs --fast | 1.03× | 9 | 8 | 5 | 1.13× |

Averages are geometric and leave out ¹. Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,821 | 1,098 | **1,017** | 1,288 |
| Angular | 1,180 | **480** | 513 | 610 |
| Solid | 1,116 | **410** | 458 | 557 |
| Svelte | 270 | **140** | 153 | 165 |
| Playwright | 618 | **291** | 344 | 345 |
| T3 Code, server | 5,306 | **2,167** | 2,544 | 2,795 |
| T3 Code, web | 2,976 | **1,270** | 1,843 | 2,239 |
| shadcn/ui, v4 site | 1,500 | **797** | 913 | 947 |
| Cal.com, web | 1,840 | **891** | 1,137 | 1,277 |
| Next.js, next | 1,086 | **492** | 525 | 609 |
| Drizzle ORM | 707 | **340** | 384 | 454 |
| Prisma, CLI | 366 | **165** | 185 | 229 |
| Zod | 689 | **269** | 345 | 382 |
| Excalidraw ¹ | 255 | 141 | 143 | **114** |
| Vite | 226 | **109** | 119 | 130 |
| Vue core | 513 | **220** | 247 | 294 |
| Hono | 172 | 90 | **86** | 108 |
| NestJS | 733 | 357 | 352 | **285** |
| tRPC, server | 200 | 103 | **96** | 112 |
| TanStack Query, React | 280 | 137 | **130** | 159 |
| TanStack Router, React | 278 | 145 | **139** | 168 |
| TanStack Start, React | 121 | 71 | 64 | **63** |
| VS Code | 7,364 | **2,706** | 2,818 | 3,429 |

## The same check again, nothing changed

`tsc` and `tsrs` with `--incremental`, tswift with its cache. tswift only has to see that nothing changed and shows
what it found before. This says nothing about a check after an edit. Milliseconds:

| Project | tsc | tsrs | tswift |
| --- | ---: | ---: | ---: |
| Effect | 445 | 222 | **22** |
| Angular | 321 | 136 | **22** |
| Solid | 252 | 93 | **20** |
| Svelte | 161 | 104 | **20** |
| Playwright | 131 | 62 | **14** |
| T3 Code, server | 432 | 164 | **23** |
| T3 Code, web | 463 | 193 | **29** |
| shadcn/ui, v4 site | 568 | 262 | **33** |
| Cal.com, web | 532 | 236 | **30** |
| Next.js, next | 217 | 110 | **20** |
| Drizzle ORM | 122 | 63 | **16** |
| Prisma, CLI | 121 | 54 | **14** |
| Zod | 82 | 46 | **13** |
| Excalidraw ¹ | 156 | 79 | **56** |
| Vite | 49 | 36 | **10** |
| Vue core | 103 | 52 | **13** |
| Hono | 51 | 33 | **9** |
| NestJS | 165 | 90 | **18** |
| tRPC, server | 87 | 51 | **14** |
| TanStack Query, React | 84 | 45 | **12** |
| TanStack Router, React | 113 | 58 | **17** |
| TanStack Start, React | 70 | 40 | **10** |
| VS Code | 1,423 | 438 | **31** |

## First check, one thread

Milliseconds:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 5,280 | 2,595 | 2,592 | **1,974** |
| Angular | 2,262 | 1,066 | 1,055 | **1,026** |
| Solid | 3,493 | 1,092 | 1,069 | **1,032** |
| Svelte | 518 | **290** | **290** | 301 |
| Playwright | 786 | 396 | 395 | **390** |
| T3 Code, server | 8,301 | 3,697 | **3,562** | 3,603 |
| T3 Code, web | 5,165 | 2,399 | 2,372 | **2,280** |
| shadcn/ui, v4 site | 3,106 | 1,409 | 1,400 | **1,274** |
| Cal.com, web | 2,684 | 1,296 | **1,288** | 1,302 |
| Next.js, next | 1,875 | 862 | **858** | 887 |
| Drizzle ORM | 648 | 319 | **317** | 326 |
| Prisma, CLI | 523 | **255** | 256 | 264 |
| Zod | 907 | 363 | **361** | 371 |
| Excalidraw ¹ | 269 | 161 | 167 | **156** |
| Vite | 334 | 153 | 154 | **143** |
| Vue core | 1,031 | 439 | **404** | 424 |
| Hono | 183 | **100** | 105 | 102 |
| NestJS | 838 | 417 | **400** | 408 |
| tRPC, server | 257 | 142 | 141 | **138** |
| TanStack Query, React | 360 | 182 | 181 | **174** |
| TanStack Router, React | 389 | 193 | **186** | 191 |
| TanStack Start, React | 131 | 78 | 78 | **77** |
| VS Code | 16,744 | 7,806 | 7,659 | **7,335** |

| Compared with | Speed of tswift | Faster | Same (within 3%) | Slower | Memory of tswift |
| --- | ---: | ---: | ---: | ---: | ---: |
| tsc | 2.16× | 22 | 0 | 0 | 0.46× |
| tsrs | 1.03× | 9 | 11 | 2 | 1.06× |
| tsrs --fast | 1.02× | 8 | 9 | 5 | 1.13× |

Peak memory in MB:

| Project | tsc | tsrs | tsrs `--fast` | tswift |
| --- | ---: | ---: | ---: | ---: |
| Effect | 3,658 | 996 | **824** | 1,071 |
| Angular | 1,025 | 414 | **409** | 454 |
| Solid | 974 | 320 | **298** | 415 |
| Svelte | 213 | 107 | **100** | 111 |
| Playwright | 457 | 219 | **210** | 221 |
| T3 Code, server | 3,245 | 1,274 | **1,210** | 1,479 |
| T3 Code, web | 1,924 | 850 | **816** | 935 |
| shadcn/ui, v4 site | 1,249 | 648 | 618 | **617** |
| Cal.com, web | 1,271 | 611 | **549** | 623 |
| Next.js, next | 848 | 397 | **392** | 429 |
| Drizzle ORM | 382 | 187 | **178** | 186 |
| Prisma, CLI | 306 | 131 | **123** | 141 |
| Zod | 540 | 198 | **192** | 243 |
| Excalidraw ¹ | 235 | 132 | 124 | **113** |
| Vite | 226 | **97** | **97** | 111 |
| Vue core | 451 | 181 | **173** | 214 |
| Hono | 126 | 60 | **56** | 62 |
| NestJS | 488 | 243 | **235** | 245 |
| tRPC, server | 164 | 81 | **73** | 79 |
| TanStack Query, React | 241 | 108 | **97** | 112 |
| TanStack Router, React | 243 | 123 | **109** | 119 |
| TanStack Start, React | 112 | 63 | **51** | 52 |
| VS Code | 7,085 | 2,428 | **2,391** | 2,653 |

## What changed since the last measurement

The last version of this file measured commit `bd4ee55` a day earlier, with the same tools and settings. Of the time that tswift took then, on
average over the 22 projects, it now takes 88% with all threads and 94% with one. On VS Code that is 59% and 84%. In the same
comparison `tsrs --fast`, which did not change, took 99% and 98%, so that much is only the day.

- Long declaration files are checked by several threads, which helped Next.js and NestJS most.
- Threads use types that others worked out, and all start at once. That helped T3 Code and Cal.com most, and takes more memory there.
- Threads no longer count the uses of the same objects, which was a tenth of the time on VS Code.
- Files that nobody imports are freed once they are checked, and types are smaller. Memory on VS Code went from 3.9 to 3.3 GB with all threads.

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
  The other tools report the same number, except on Angular, where it depends on the threads: with one,
  all report 984. With all, `tsc` and `tsrs` report 986, `tsrs --fast` 989 and tswift 984.
