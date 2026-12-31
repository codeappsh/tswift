import Foundation
import Testing
@testable import TSwift

/// What an editor shows about a file while somebody works on it.
@Suite struct ProblemTests {
    /// Each problem as its severity, the text it is about, and the first line of its message.
    private func problems(_ text: String, in path: String = "main.ts", _ example: Example) throws -> [String] {
        try #require(example.problems(text, in: path)).map { problem in
            let units = Array(text.utf16)[problem.range]
            return "\(problem.severity) [\(String(decoding: units, as: UTF16.self))] \(problem.message.prefix { $0 != "\n" })"
        }
    }

    @Test func errorsOfTypesAndSyntax() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try problems("export const a: string = 1", example) == ["error [a] Type 'number' is not assignable to type 'string'."])
        #expect(try problems("export const a = (1", example) == ["error [] ')' expected."])
        #expect(try problems("export const a = 1", example) == [])
    }

    @Test func placesAreInUTF16() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try problems("export const é = '😀'; missing; other", example) == [
            "error [missing] Cannot find name 'missing'.", "error [other] Cannot find name 'other'.",
        ])
    }

    @Test func explanationsAreFurtherLines() throws {
        let example = try Example(["main.ts": "export {}"])
        let found = try #require(example.problems("export const a: { b: { c: string } } = null! as { b: { c: number } }", in: "main.ts"))
        #expect(found.count == 1 && found[0].code == 2322)
        #expect(found[0].message.split(separator: "\n").count > 1 && found[0].message.contains("\n  "))
    }

    @Test func unusedAndDeprecatedNamesAreWarnings() throws {
        let example = try Example(["old.ts": "/** @deprecated */ export function old() {}\nexport const size = 1"])
        let found = try problems("import { old, size } from './old'\nold()\nconst spare = 1\nexport const f = (event: string) => 1", example)
        #expect(found == [
            "warning [old] 'old' is deprecated.", "warning [size] 'size' is declared but its value is never read.",
            "warning [old] The signature '(): void' of 'old' is deprecated.",
            "warning [spare] 'spare' is declared but its value is never read.",
        ])
    }

    @Test func commentsCanSilenceErrors() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try problems("// @ts-ignore\nexport const a: string = 1", example) == [])
        #expect(try problems("// @ts-nocheck\nexport const a: string = 1", example) == [])
    }

    @Test func editsInOtherFilesCount() throws {
        let example = try Example(["size.ts": "export const size = 1", "main.ts": "export {}"])
        let text = "import { size } from './size'\nexport const a: number = size"
        #expect(try problems(text, example) == [])
        _ = try problems("export const size = ''", in: "size.ts", example)
        #expect(try problems(text, example) == ["error [a] Type 'string' is not assignable to type 'number'."])
        _ = try problems("export const size = 2", in: "size.ts", example)
        #expect(try problems(text, example) == [])
    }

    /// Completions ask the same checker about code that is half written.
    @Test func completionsLeaveNothingBehind() throws {
        let example = try Example(["main.ts": "export {}"])
        let text = "const text = ''\nexport const a = text."
        let before = try problems(text, example)
        _ = try example.list(text + "‸")
        #expect(try problems(text, example) == before)
        #expect(try problems(text + "length", example) == [])
        _ = try example.list(text + "‸length")
        #expect(try problems(text + "length", example) == [])
    }

    @Test func referencedProjectsHaveTheirOwnFiles() throws {
        let example = try Example([
            "tsconfig.json": #"{"files":[],"references":[{"path":"./tsconfig.app.json"},{"path":"./tsconfig.node.json"}]}"#,
            "tsconfig.app.json": #"{"include":["src"]}"#, "tsconfig.node.json": #"{"files":["tool.ts"]}"#,
            "src/main.ts": "", "tool.ts": "", "plain/jsconfig.json": "{}", "plain/a.js": "",
        ])
        func name(_ path: String) -> String? { ProjectSession.configuration(for: "\(example.folder)/\(path)").map { String($0.dropFirst(example.folder.count + 1)) } }
        #expect(name("src/main.ts") == "tsconfig.app.json")
        #expect(name("tool.ts") == "tsconfig.node.json")
        #expect(name("elsewhere.ts") == "tsconfig.json")
        #expect(name("plain/a.js") == "plain/jsconfig.json")
        // These leave out JavaScript.
        #expect(name("src/main.js") == nil)
    }
}
