# tswift

A TypeScript type checker for the Mac: Microsoft's TypeScript 7 compiler, ported to Swift for Apple silicon.

```bash
npm install --save-dev tswift typescript
npx tswift            # checks the project in this folder
npx tswift -p <path>  # or another one
```

It only checks types and writes no files. It ends with an error status if there are errors.

It needs Apple silicon and macOS 26 or later. It installs on other systems too, where it runs the project's own `tsc` and says so.
Errors about declaration files (`declaration: true`) are not reported yet.

Not made or endorsed by Microsoft. Apache 2.0, see LICENSE and NOTICE.
