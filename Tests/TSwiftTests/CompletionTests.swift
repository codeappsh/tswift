import Foundation
import Testing
@testable import TSwift
import TypeScriptLibrary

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

    /// Types are kept between edits, but only as long as nothing that was seen of the edited file is in them.
    @Test func editsReachFilesThatImportEachOther() throws {
        let a = "import { make } from './b'; export interface Item { first: 1 }\n"
        let example = try Example(["a.ts": a, "b.ts": "import type { Item } from './a'; export function make() { return { item: null! as Item, own: 1 } }"])
        #expect(try example.labels(a + "make().item.‸", in: "a.ts") == ["first"])
        #expect(try example.labels(a.replacing("first", with: "second") + "make().item.‸", in: "a.ts") == ["second"])
        #expect(try example.labels("export function make() { return { ‸other: 1 } }", in: "b.ts").isEmpty == false)
        #expect(try example.labels(a + "make().‸", in: "a.ts") == ["other"])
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

    @Test func tagsAndParametersInComments() throws {
        let example = try Example(["main.ts": ""])
        let function = "export function f(first: number, second = 2) {}"
        #expect(try example.labels("/** @depre‸ */ \(function)").contains("deprecated"))
        #expect(try example.list("/** @depre‸cated */ \(function)")?.word == 5..<15)
        #expect(try example.labels("/**\n * mail me@home‸\n */ \(function)").isEmpty)
        #expect(try example.labels("/**\n * @param f‸\n */ \(function)") == ["first", "second"])
        #expect(try example.labels("/**\n * @param first one\n * @param {number} ‸\n */ \(function)") == ["second"])
    }

    @Test func typesInCommentsOfJavaScript() throws {
        let example = try Example(["main.js": "", "types.d.ts": "export interface Alpha { one: 1 }\nexport type Beta = Alpha | null"], options: ["allowJs": "true", "checkJs": "true"])
        let start = "/** @import { Alpha } from './types' */\n"
        #expect(try example.labels(start + "/** @type {Al‸} */\nexport let x", in: "main.js").contains("Alpha"))
        #expect(try example.labels("/** @template T\n * @param {T‸} a */\nexport function f(a) {}", in: "main.js").contains("T"))
        #expect(try example.labels("/** @type {import('./types').‸} */\nexport let x", in: "main.js") == ["Alpha", "Beta"])
        #expect(try example.labels("/** @import { Alpha, ‸ } from './types' */\nexport {}", in: "main.js").contains("Beta"))
        #expect(try !example.labels(start + "export let x = Al‸", in: "main.js").contains("Alpha"))
        let list = try example.listWithImports("/** @type {Be‸} */\nexport let x", in: "main.js")
        #expect(list?.items.first { $0.label == "Beta" }?.insertText == "import(\"./types\").Beta")
    }

    @Test func nothingInCommentsAndText() throws {
        let example = try Example(["main.ts": ""])
        #expect(try example.list("// a‸") == nil)
        #expect(try example.list("const a = 'b‸'")?.items.isEmpty ?? true)
        #expect(try example.labels("/** @‸ */ const a = 1").contains("param"))
    }
}

/// Without any `tsconfig.json`.
struct LooseFileTests {
    private let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)

    private func session(_ files: [String: String]) throws -> ProjectSession {
        for (path, text) in files {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return ProjectSession(looseFilesIn: folder.path)
    }

    private func labels(_ text: String, in path: String, _ session: ProjectSession) -> [String] {
        let path = folder.appending(path: path).path
        session.setText(text, of: path)
        session.waitForImports()
        return session.completions(in: path, at: text.utf16.count)?.items.map(\.label) ?? []
    }

    @Test(arguments: ["main.js", "main.jsx", "main.mjs", "main.cjs", "main.ts", "main.tsx"]) func knowNamesAndImports(path: String) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try session(["other.js": "export const answer = { deep: 1 }", "unrelated.js": "export const unrelated = 1"])
        #expect(labels("[1].filte", in: path, session).contains("filter"))
        #expect(labels("import { answer } from './other.js'\nanswer.", in: path, session).contains("deep"))
        #expect(!labels("export const a = 1\nunrel", in: path, session).contains("unrelated"))
    }

    @Test func knowPackages() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try session([
            "package.json": #"{"dependencies":{"tool":"1"}}"#,
            "node_modules/tool/package.json": #"{"name":"tool","version":"1.0.0","types":"index.d.ts"}"#,
            "node_modules/tool/index.d.ts": "export declare const hammer: { hit(): void }",
            "node_modules/@types/place/package.json": #"{"name":"@types/place","version":"1.0.0","types":"index.d.ts"}"#,
            "node_modules/@types/place/index.d.ts": "declare const everywhere: number",
        ])
        #expect(labels("import { hammer } from 'tool'\nhammer.", in: "main.js", session).contains("hit"))
        #expect(labels("export const a = 1\neveryw", in: "main.js", session).contains("everywhere"))
        #expect(labels("export const a = 1\nhamm", in: "src/main.js", session).contains("hammer"))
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
