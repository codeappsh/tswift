// Usage: node npm/build.mjs [--binary <path>]
//
// Builds tswift and packs the two npm packages next to this file into .build/npm. Publishes nothing.
// The version is in both package.json files, and once more where tswift asks for the Mac program. All three have to match.
// With --binary, packs a program that is built already.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const out = path.join(root, ".build/npm");
const [flag, binary] = process.argv.slice(2);
if (flag && (flag !== "--binary" || !binary)) {
  console.error("usage: node npm/build.mjs [--binary <path>]");
  process.exit(1);
}
const run = (program, ...args) => execFileSync(program, args, { cwd: root, stdio: ["ignore", "inherit", "inherit"] });

const manifest = name => JSON.parse(fs.readFileSync(path.join(root, "npm", name, "package.json"), "utf8"));
const command = manifest("tswift");
const versions = [command.version, manifest("tswift-darwin-arm64").version, command.optionalDependencies["@codeappsh/tswift-darwin-arm64"]];
if (new Set(versions).size > 1) {
  console.error(`The versions do not match:
  ${versions[0]}  version in npm/tswift/package.json
  ${versions[1]}  version in npm/tswift-darwin-arm64/package.json
  ${versions[2]}  optionalDependencies in npm/tswift/package.json`);
  process.exit(1);
}

if (!binary) run("swift", "build", "-c", "release", "--product", "tswift");
fs.rmSync(out, { recursive: true, force: true });

for (const name of ["tswift-darwin-arm64", "tswift"]) {
  const folder = path.join(out, name);
  fs.cpSync(path.join(root, "npm", name), folder, { recursive: true });
  for (const file of ["LICENSE", "NOTICE"]) fs.copyFileSync(path.join(root, file), path.join(folder, file));
}

const mac = path.join(out, "tswift-darwin-arm64");
const program = path.join(mac, "tswift");
fs.copyFileSync(path.resolve(binary ?? path.join(root, ".build/release/tswift")), program);
fs.chmodSync(program, 0o755);
run("strip", program);
// Apple silicon only runs signed programs, and strip changes what was signed.
run("codesign", "--force", "--sign", "-", program);
fs.cpSync(path.join(root, "Sources/TypeScriptLibrary/Declarations"), path.join(mac, "lib"), { recursive: true });

for (const folder of [mac, path.join(out, "tswift")]) run("npm", "pack", folder, "--pack-destination", out);
