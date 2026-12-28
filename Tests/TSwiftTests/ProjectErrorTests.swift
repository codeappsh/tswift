import Foundation
import Testing
@testable import TSwift

/// Errors that come from how the files of a project, and other projects, are put together.
@Suite struct ProjectErrorTests {
    private let files = [
        "app/tsconfig.json": #"{"compilerOptions":{"noLib":true,"types":[],"module":"esnext","moduleResolution":"bundler"},"files":["main.ts"],"references":[{"path":"../core"}]}"#,
        "app/main.ts": "/// <reference path='basics.d.ts' />\nimport { size } from '../core/src/size';\nexport const wrong: string = size;",
        "app/basics.d.ts": "interface Array<T> {} interface Boolean {} interface CallableFunction {} interface NewableFunction {} interface Function {} interface IArguments {} interface Number {} interface Object {} interface RegExp {} interface String {}",
        "core/tsconfig.json": #"{"compilerOptions":{"noLib":true,"composite":true,"outDir":"out","rootDir":"src"},"files":["src/size.ts"]}"#,
        "core/src/size.ts": "export const size = 'a text here';",
    ]

    /// - Parameter links: Symbolic links to folders, by their path.
    private func errors(_ added: [String: String] = [:], links: [String: String] = [:]) throws -> [String] {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (path, text) in files.merging(added, uniquingKeysWith: { _, new in new }) {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        for (path, target) in links {
            let link = folder.appending(path: path)
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appending(path: target))
        }
        let report = ProjectTool(path: folder.appending(path: "app").path, threads: 1, libraryDirectory: folder.path).check()
        return try #require(report).errors.split(separator: "\n").map { line in
            String(line[(line.firstRange(of: "error TS")?.lowerBound ?? line.startIndex)...]).replacing(folder.path, with: "")
        }.sorted()
    }

    @Test func outputThatIsMissing() throws {
        let found = try errors()
        #expect(found == [
            "error TS6305: Output file '/core/out/size.d.ts' has not been built from source file '/core/src/size.ts'.",
        ])
    }

    @Test func outputCountsInsteadOfTheSource() throws {
        let found = try errors(["core/out/size.d.ts": "export declare const size: number;"])
        #expect(found == [
            "error TS2322: Type 'number' is not assignable to type 'string'.",
        ])
    }

    /// The package only exports its sources, while the program has what is built from them.
    @Test func typesOfOtherProjectsCanBeNamed() throws {
        let settings = #"{"compilerOptions":{"noLib":true,"types":[],"module":"esnext","moduleResolution":"bundler","declaration":true},"files":["main.ts"],"references":[{"path":"../core"}]}"#
        let found = try errors([
            "app/tsconfig.json": settings, "app/package.json": #"{"name":"app","dependencies":{"core":"*"}}"#,
            "app/main.ts": "/// <reference path='basics.d.ts' />\nimport { make } from 'core/make';\nexport const made = make();",
            "core/package.json": #"{"name":"core","exports":{"./*":"./src/*.ts"}}"#,
            "core/tsconfig.json": #"{"compilerOptions":{"noLib":true,"composite":true,"outDir":"out","rootDir":"src"},"include":["src"]}"#,
            "core/src/make.ts": "import type { Made } from './made';\nexport declare function make(): Made;",
            "core/src/made.ts": "export interface Made { size: number }",
            "core/out/make.d.ts": "import type { Made } from './made';\nexport declare function make(): Made;",
            "core/out/made.d.ts": "export interface Made { size: number }",
        ], links: ["app/node_modules/core": "core"])
        #expect(found == [])
    }

    @Test func noTypesWithoutFiles() throws {
        let settings = #"{"compilerOptions":{"noLib":true,"types":["gone"]},"include":["nothing"]}"#
        let found = try errors(["app/tsconfig.json": settings])
        #expect(found.count == 1 && found[0].hasPrefix("error TS18003"))
    }

    @Test func projectsThatAreMissing() throws {
        let settings = #"{"compilerOptions":{"noLib":true,"types":[]},"files":["main.ts"],"references":[{"path":"../gone"}]}"#
        #expect(try errors(["app/tsconfig.json": settings]) == ["error TS6053: File '/gone' not found."])
    }

    @Test func referencedProjectsHaveToBeComposite() throws {
        let settings = #"{"compilerOptions":{"noLib":true,"noEmit":true},"files":["src/size.ts"]}"#
        let found = try errors(["core/tsconfig.json": settings, "core/src/size.d.ts": "export declare const size: string;"])
        #expect(found.contains("error TS6306: Referenced project '/core' must have setting \"composite\": true."))
        #expect(found.contains("error TS6310: Referenced project '/core' may not disable emit."))
    }

    @Test func capitalsInImports() throws {
        let settings = #"{"compilerOptions":{"noLib":true,"types":[],"moduleResolution":"bundler","module":"esnext"},"files":["main.ts","other.ts"]}"#
        let found = try errors([
            "app/tsconfig.json": settings, "app/Tools.ts": "export class Tool { private size = 1 }",
            "app/main.ts": "/// <reference path='basics.d.ts' />\nimport { Tool } from './Tools';\nexport const tool = new Tool();",
            "app/other.ts": "import { Tool } from './tools';\nimport { tool } from './main';\nexport const same: Tool = tool;",
        ])
        #expect(found == ["error TS1149: File name '/app/tools.ts' differs from already included file name '/app/Tools.ts' only in casing."])
    }

    @Test func patternsAreShownAsWritten() throws {
        let settings = #"{"extends":"../core/base.json","include":["./src"]}"#
        let found = try errors(["app/tsconfig.json": settings, "core/base.json": #"{"exclude":["out"]}"#])
        #expect(found == ["error TS18003: No inputs were found in config file '/app/tsconfig.json'. "
            + #"Specified 'include' paths were '["./src"]' and 'exclude' paths were '["../core/out"]'."#])
    }
}
