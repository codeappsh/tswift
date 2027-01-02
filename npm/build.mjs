// Usage: node npm/build.mjs
//
// Builds tswift and puts it into the two npm packages next to this file. `npm publish` and `bun publish` run it first, in
// either folder, so what they upload is always up to date. Publish tswift-darwin-arm64 before tswift, which needs it.
// The version is the one in tswift/package.json. It is copied to the other places that have it, except for the picture in the
// README: change it in docs/badges/npm-light.svg and npm-dark.svg.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const command = path.join(root, "npm/tswift");
const mac = path.join(root, "npm/tswift-darwin-arm64");
// Package.swift takes a build without SHLVL for one of Xcode's, which only runs on newer systems.
const env = { SHLVL: "1", ...process.env };
// What the tools say goes to stderr, as stdout can be the output of `npm publish --json`.
const run = (program, ...args) => execFileSync(program, args, { cwd: root, env, stdio: ["ignore", 2, 2] });

const { version } = JSON.parse(fs.readFileSync(path.join(command, "package.json"), "utf8"));
function setVersion(folder, line) {
  const file = path.join(folder, "package.json");
  const text = fs.readFileSync(file, "utf8");
  if (!line.test(text)) throw new Error(`${file} has no version to set`);
  const updated = text.replace(line, `$1"${version}"`);
  if (updated !== text) fs.writeFileSync(file, updated);
}
setVersion(mac, /^(  "version": )".*"/m);
setVersion(command, /^(    "@codeappsh\/tswift-darwin-arm64": )".*"/m);

run("swift", "build", "-c", "release", "--product", "tswift");
const program = path.join(mac, "tswift");
// A new file, as macOS remembers the signature of the old one.
fs.rmSync(program, { force: true });
fs.copyFileSync(path.join(root, ".build/release/tswift"), program);
fs.chmodSync(program, 0o755);
run("strip", program);
// Apple silicon only runs signed programs, and strip changes what was signed.
run("codesign", "--force", "--sign", "-", program);

fs.rmSync(path.join(mac, "lib"), { recursive: true, force: true });
fs.cpSync(path.join(root, "Sources/TypeScriptLibrary/Declarations"), path.join(mac, "lib"), { recursive: true });
for (const folder of [mac, command]) {
  for (const file of ["LICENSE", "NOTICE"]) fs.copyFileSync(path.join(root, file), path.join(folder, file));
}
console.error(`tswift ${version} is built, in npm/`);
