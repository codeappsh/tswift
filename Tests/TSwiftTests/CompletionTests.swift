import Foundation
import Testing
@testable import TSwift
import TypeScriptLibrary

/// A project in a temporary folder. In the text of a file, `‸` is the cursor.
private final class Example {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString).path
    private var session: ProjectSession?

    init(_ files: [String: String]) throws {
        let settings = #"{"compilerOptions":{"noLib":true,"strict":true,"jsx":"preserve","module":"esnext","moduleResolution":"bundler","types":[]}}"#
        let basics = """
            interface Array<T> { length: number; [n: number]: T } interface Boolean {} interface Function {} interface IArguments {}
            interface Number {} interface Object {} interface RegExp {} interface String { length: number; trim(): string }
            """
        for (path, text) in files.merging(["tsconfig.json": settings, "basics.d.ts": basics], uniquingKeysWith: { own, _ in own }) {
            let url = URL(filePath: "\(folder)/\(path)")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        session = ProjectSession(path: folder, libraryDirectory: folder)
    }

    deinit { try? FileManager.default.removeItem(atPath: folder) }

    func list(_ text: String, in path: String = "main.ts") throws -> CompletionList? {
        let parts = text.split(separator: "‸", maxSplits: 1, omittingEmptySubsequences: false)
        let session = try #require(session)
        session.setText(parts.joined(), of: "\(folder)/\(path)")
        return session.completions(in: "\(folder)/\(path)", at: parts[0].utf16.count)
    }

    func labels(_ text: String, in path: String = "main.ts") throws -> [String] {
        try list(text, in: path)?.items.map(\.label).sorted() ?? []
    }
}

@Suite struct CompletionTests {
    @Test func membersOfAHalfTypedAccess() throws {
        let example = try Example(["main.ts": ""])
        #expect(try example.labels("const user = { name: '', age: 1 }; user.‸") == ["age", "name"])
        #expect(try example.labels("const user = { name: '', age: 1 };\nif (user.na‸\nlet after = 1") == ["age", "name"])
    }

    @Test func namesInScope() throws {
        let example = try Example(["main.ts": ""])
        let labels = try example.labels("function f(first: number) { const second = 1; ‸ } function g(third: number) {}")
        #expect(Set(["first", "second", "f", "g", "return"]).isSubset(of: labels))
        #expect(!labels.contains("third"))
    }

    @Test func wordAtTheCursorIsInUTF16() throws {
        let example = try Example(["main.ts": ""])
        let list = try #require(try example.list("const text = '🎉é'; text.tr‸"))
        #expect(list.word == 25..<27)
    }

    @Test func missingPropertiesAndTheirValues() throws {
        let example = try Example(["main.ts": "", "options.ts": "export interface Options { size: 'small' | 'large'; wide?: boolean }"])
        let start = "import type { Options } from './options'; const o: Options = "
        #expect(try example.labels(start + "{ size: 'small', ‸ }") == ["wide"])
        #expect(try example.labels(start + "{ size: '‸' }") == ["large", "small"])
    }

    @Test func attributesOfAComponent() throws {
        let example = try Example([
            "main.tsx": "",
            "button.tsx": "declare global { namespace JSX { interface Element {} interface IntrinsicElements { div: { id?: string } } } }\nexport function Button(props: { kind: 'plain' | 'bold'; label?: string }) { return <div /> }",
        ])
        #expect(try example.labels("import { Button } from './button'; const b = <Button ‸ />", in: "main.tsx") == ["kind", "label"])
        #expect(try example.labels("import { Button } from './button'; const b = <Button kind='‸' />", in: "main.tsx") == ["bold", "plain"])
        #expect(try example.labels("const b = <div ‸", in: "main.tsx") == ["id"])
    }

    @Test func pathsAndNamesOfImports() throws {
        let example = try Example(["main.ts": "", "parts/list.ts": "export const one = 1, two = 2", "parts/deep/x.ts": "export {}", "package.json": #"{"dependencies":{"some-package":"1"}}"#])
        #expect(try example.labels("import { } from './‸'") == ["basics", "package.json", "parts", "tsconfig.json"])
        #expect(try example.labels("import { } from './parts/‸'") == ["deep", "list"])
        #expect(try example.labels("import { } from '‸'") == ["some-package"])
        #expect(try example.labels("import { one, ‸ } from './parts/list'").contains("two"))
    }

    @Test func otherFilesSeeAnEdit() throws {
        let example = try Example(["main.ts": "", "other.ts": "export const before = 1"])
        #expect(try example.labels("import * as other from './other'; other.‸") == ["before"])
        _ = try example.list("export const after = 1‸", in: "other.ts")
        #expect(try example.labels("import * as other from './other'; other.‸") == ["after"])
    }

    @Test func nothingInCommentsAndText() throws {
        let example = try Example(["main.ts": ""])
        #expect(try example.list("// a‸") == nil)
        #expect(try example.list("const a = 'b‸'")?.items.isEmpty ?? true)
        #expect(try example.labels("/** @‸ */ const a = 1").contains("param"))
    }
}

@Test func libraryComesWithThePackage() throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data(#"{"compilerOptions":{"types":[]}}"#.utf8).write(to: folder.appending(path: "tsconfig.json"))
    let text = "[1].filte"
    try Data(text.utf8).write(to: folder.appending(path: "main.ts"))
    let session = try #require(ProjectSession(path: folder.path))
    let list = try #require(session.completions(in: folder.appending(path: "main.ts").path, at: text.utf16.count))
    #expect(list.items.contains { $0.label == "filter" })
}
