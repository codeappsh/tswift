# tswift

A TypeScript type checker for the Mac: Microsoft's TypeScript 7 compiler, ported to Swift for Apple silicon.

```bash
npx {package}
```

That checks the project in this folder. To add it to a project, so that `npx tswift` or a script can run it:

```bash
npm i -D {package}
```

It only checks types and writes no files. It ends with an error status if there are errors.
`-p <path>` checks another project.

It needs Apple silicon and macOS 26 or later. It installs on other systems too, where it runs the project's own `tsc` and says so,
or fails if the project has no `typescript`.

Not made or endorsed by Microsoft. Apache 2.0, see LICENSE and NOTICE.
