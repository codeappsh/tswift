// Usage: node npm/build.mjs <version> [--binary <path>]
//
// Builds tswift and packs both npm packages into .build/npm. Publishes nothing.
// With --binary, packs a program that is built already.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

/** The npm organization or user that both packages belong to. npm turns down plain `tswift`, as it is too close to other names. */
const scope = "@codeappsh";

const root = path.resolve(import.meta.dirname, "..");
const [version, flag, given] = process.argv.slice(2);
if (!/^\d+\.\d+\.\d+(-[\w.]+)?$/.test(version ?? "") || (flag && (flag !== "--binary" || !given))) {
  console.error("usage: node npm/build.mjs <version> [--binary <path>]");
  process.exit(1);
}
const run = (program, ...args) => execFileSync(program, args, { cwd: root, stdio: ["ignore", "inherit", "inherit"] });
if (!given) run("swift", "build", "-c", "release", "--product", "tswift");

const out = path.join(root, ".build/npm");
fs.rmSync(out, { recursive: true, force: true });
const shared = {
  // Packages with a scope are private unless they say otherwise.
  publishConfig: { access: "public" },
  version, license: "Apache-2.0", homepage: "https://github.com/codeappsh/tswift",
  repository: { type: "git", url: "git+https://github.com/codeappsh/tswift.git" },
};
function pack(name, manifest, fill) {
  const folder = path.join(out, name.split("/").pop());
  fs.mkdirSync(folder, { recursive: true });
  for (const file of ["LICENSE", "NOTICE"]) fs.copyFileSync(path.join(root, file), path.join(folder, file));
  fill(folder);
  fs.writeFileSync(path.join(folder, "package.json"), JSON.stringify({ name, ...shared, ...manifest }, null, 2) + "\n");
  run("npm", "pack", folder, "--pack-destination", out);
}

const name = `${scope}/tswift`;
const native = `${scope}/tswift-darwin-arm64`;
pack(native, {
  description: "The Mac program of tswift, for Apple silicon", os: ["darwin"], cpu: ["arm64"],
  preferUnplugged: true, files: ["tswift", "lib", "NOTICE"],
}, folder => {
  const program = path.join(folder, "tswift");
  fs.copyFileSync(path.resolve(given ?? path.join(root, ".build/release/tswift")), program);
  fs.chmodSync(program, 0o755);
  run("strip", program);
  // Apple silicon only runs signed programs, and strip changes what was signed.
  run("codesign", "--force", "--sign", "-", program);
  fs.cpSync(path.join(root, "Sources/TypeScriptLibrary/Declarations"), path.join(folder, "lib"), { recursive: true });
  fs.writeFileSync(path.join(folder, "README.md"), `The Mac program of [tswift](https://www.npmjs.com/package/${name}). Install that one.\n`);
});
pack(name, {
  description: "A fast TypeScript type checker for Apple silicon Macs", keywords: ["typescript", "typecheck", "tsc", "swift", "macos"],
  bin: { tswift: "bin/tswift.mjs" }, files: ["bin", "NOTICE"], engines: { node: ">=16.20.0" },
  optionalDependencies: { [native]: version },
}, folder => {
  fs.cpSync(path.join(root, "npm/bin"), path.join(folder, "bin"), { recursive: true });
  fs.chmodSync(path.join(folder, "bin/tswift.mjs"), 0o755);
  const readme = fs.readFileSync(path.join(root, "npm/README.md"), "utf8").replaceAll("{package}", name);
  fs.writeFileSync(path.join(folder, "README.md"), readme);
});
