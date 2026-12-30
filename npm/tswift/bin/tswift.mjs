#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";

const require = createRequire(import.meta.url);
const { version: ownVersion, optionalDependencies } = require("../package.json");

const usage = `usage: tswift [<project>] [--threads <count>] [--no-cache]
       tswift -p <project>

Checks a TypeScript project and writes no files. <project> is a folder or a tsconfig.json, by default this folder.
On anything but a Mac with Apple silicon and macOS 26 or later, it runs the project's own tsc instead and says so.`;

function fail(message) {
  console.error(`tswift: ${message}`);
  process.exit(1);
}

let project;
let threads;
let usesCache = true;
const words = process.argv.slice(2);
if (words[0] === "check") words.shift();
while (words.length) {
  const word = words.shift();
  if (word === "-h" || word === "--help") { console.log(usage); process.exit(0); }
  if (word === "-v" || word === "--version") { console.log(ownVersion); process.exit(0); }
  if (word === "--noEmit") continue;
  if (word === "--no-cache") { usesCache = false; continue; }
  if (word === "--threads") {
    threads = words.shift();
    if (!/^[1-9]\d*$/.test(threads || "")) fail("--threads needs a number");
    continue;
  }
  const isNamed = word === "-p" || word === "--project";
  if (!isNamed && word.startsWith("-")) fail(`unknown option ${word}\n${usage}`);
  if (project !== undefined) fail("only one project can be checked at a time");
  project = isNamed ? words.shift() : word;
  if (!project) fail(`${word} needs a project`);
}
project = project || ".";

function run(program, args) {
  const result = spawnSync(program, args, { stdio: "inherit" });
  if (result.error) fail(result.error.message);
  // A program that a signal ended has no status. It must not count as a success.
  process.exit(result.status === null ? 128 + (os.constants.signals[result.signal] || 0) : result.status);
}

/** Why tswift cannot run here, or nothing. Darwin 25 is macOS 26. */
function obstacle() {
  if (process.env.TSWIFT_FALLBACK) return "TSWIFT_FALLBACK is set";
  if (process.platform !== "darwin") return `it only runs on macOS, not on ${process.platform}`;
  if (process.arch !== "arm64") return "it needs Apple silicon, and an arm64 version of Node";
  if (parseInt(os.release(), 10) < 25) return "it needs macOS 26 or later";
}

const reason = obstacle();
if (!reason) {
  const [native] = Object.keys(optionalDependencies);
  let folder;
  try {
    folder = path.dirname(require.resolve(`${native}/package.json`));
  } catch {
    fail(`the package ${native} is missing. Install again, with optional dependencies.`);
  }
  run(path.join(folder, "tswift"), [
    "check", project, path.join(folder, "lib"), ...(threads ? [threads] : []), ...(usesCache ? [] : ["--no-cache"]),
  ]);
}

// Said on stderr each time, so that nobody takes the result for one of tswift.
const start = path.resolve(project);
let manifest;
try {
  manifest = createRequire(path.join(start.endsWith(".json") ? path.dirname(start) : start, "_.js")).resolve("typescript/package.json");
} catch {
  fail(`NOT CHECKED: ${reason}, and the project has no typescript package to use instead. Add it with: npm i typescript`);
}
const { version, bin } = JSON.parse(fs.readFileSync(manifest, "utf8"));
console.error(`tswift: NOT USED, because ${reason}. Checking with the project's tsc ${version} instead.`);
run(process.execPath, [path.join(path.dirname(manifest), bin.tsc), "--noEmit", "-p", project]);
