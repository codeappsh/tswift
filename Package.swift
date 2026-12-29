// swift-tools-version: 6.2
import PackageDescription

/// Release builds are optimized for what the checker was seen doing on real projects, which saves 12 to 18% of the
/// work. `tswift-profile` records that, and sets the variable to build the version that takes notes.
let isRecording = Context.environment["TSWIFT_RECORDS_PROFILE"] != nil
let profile = isRecording ? "-ir-profile-generate" : "-ir-profile-use=\(Context.packageDirectory)/Profile/tswift.profdata"

/// Without optimization the checker takes 30 times as long. So debug builds of an app that Xcode makes have an optimized one too.
/// Those started in a shell, to work on tswift itself, build quickly and keep all checks.
let isFromShell = Context.environment["SHLVL"] != nil

/// Xcode also makes release builds for Intel up to macOS 26, and tswift only knows Apple silicon.
let system = isFromShell ? "26.0" : "27.0"

let package = Package(
    name: "tswift",
    platforms: [.macOS(system)],
    products: [
        .library(name: "TSwift", targets: ["TSwift", "TypeScriptLibrary"]),
        .executable(name: "tswift", targets: ["tswift-cli"]),
    ],
    targets: [
        // One module on purpose: the optimizer sees every hot path at once.
        // The checks for overlapping access to variables cost about a tenth of the time. Debug builds keep them.
        // The machine code is made in one piece as well, as inlining across files saves another tenth.
        .target(name: "TSwift", swiftSettings: [
            .unsafeFlags(["-enforce-exclusivity=unchecked", "-Xfrontend", profile,
                          "-Xfrontend", "-enable-single-module-llvm-emission"],
                         .when(configuration: .release)),
            .unsafeFlags(isFromShell ? [] : ["-O", "-enforce-exclusivity=unchecked"], .when(configuration: .debug)),
        ]),
        // Microsoft's lib.*.d.ts files, for editors.
        .target(name: "TypeScriptLibrary", dependencies: ["TSwift"], resources: [.copy("Declarations")]),
        .executableTarget(name: "tswift-cli", dependencies: ["TSwift"],
                          linkerSettings: [.unsafeFlags(isRecording ? ["-profile-generate"] : ["-Xlinker", "-dead_strip_dylibs"])]),
        // Records how the checker runs, for the release builds after it.
        .executableTarget(name: "tswift-profile"),
        // Writes the AST, kind and diagnostic tables from Microsoft's schema.
        .executableTarget(name: "tswift-gen"),
        .testTarget(name: "TSwiftTests", dependencies: ["TSwift", "TypeScriptLibrary", "tswift-cli"]),
    ]
)
