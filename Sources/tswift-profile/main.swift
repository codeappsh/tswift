import Foundation

// Usage: swift run tswift-profile <folder of the TypeScript library files> <project> [<project> …]
//
// Builds a version of the tool that counts what it does, checks the projects with it, and keeps the counts in
// Profile/tswift.profdata. They say how often each part of the code ran, and nothing about the projects.
// Worth repeating after larger changes: code that changed since is optimized as if there were no counts for it.
let arguments = CommandLine.arguments.dropFirst()
guard let library = arguments.first, arguments.count > 1 else {
    print("usage: tswift-profile <library folder> <project> [<project> …]")
    exit(1)
}

let package = URL(filePath: FileManager.default.currentDirectoryPath)
let build = package.appending(path: ".build/recording")
let counts = build.appending(path: "counts")

func run(_ command: [String], in folder: URL = package, _ variables: [String: String] = [:]) throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = command
    process.currentDirectoryURL = folder
    process.environment = ProcessInfo.processInfo.environment.merging(variables) { $1 }
    try process.run()
    process.waitUntilExit()
}

/// The files say which of two ways of counting they are from. The package build hides the symbol that this comes from,
/// and they claim the other one. Bit 56 of the version, which follows the 8 bytes that start every such file, is what counts.
func markAsCompilerLevel(_ path: String) throws {
    var file = try Data(contentsOf: URL(filePath: path))
    file[15] |= 1
    try file.write(to: URL(filePath: path))
}

try? FileManager.default.removeItem(at: counts)
try FileManager.default.createDirectory(at: counts, withIntermediateDirectories: true)
try run(["swift", "build", "-c", "release", "--product", "tswift", "--scratch-path", build.path], ["TSWIFT_RECORDS_PROFILE": "1"])
for project in arguments.dropFirst() {
    // With as many threads as there are, too, as the threads take turns in other ways than one does.
    for threads in ["1", "0"] {
        try run([build.appending(path: "release/tswift").path, "check", ".", library, threads, "--no-cache"],
                in: URL(filePath: project), ["LLVM_PROFILE_FILE": counts.path + "/%p.profraw"])
    }
}
let recorded = try FileManager.default.contentsOfDirectory(atPath: counts.path).map { counts.path + "/" + $0 }
try recorded.forEach(markAsCompilerLevel)
try run(["xcrun", "llvm-profdata", "merge", "-sparse"] + recorded + ["-o", "Profile/tswift.profdata"])
// The package build does not know that the compiler reads this file, and would keep what it built before.
try? FileManager.default.removeItem(at: package.appending(path: ".build/out/Intermediates.noindex/tswift.build/Release/TSwift-t.build"))
