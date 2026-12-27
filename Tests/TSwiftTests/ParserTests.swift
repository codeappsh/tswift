import Foundation
import Testing
@testable import TSwift

/// Parses code from a temporary file and hands the result to `body`.
private func parse<T>(_ code: String, as name: String = "a.ts", _ body: (SourceFile) -> T) throws -> T {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: name)
    try Data(code.utf8).write(to: file)
    let result = ParseTools.withFile(file.path, body)
    return try #require(result)
}

private func statementKinds(_ code: String, as name: String = "a.ts") throws -> [String] {
    try parse(code, as: name) { file in
        var kinds: [String] = []
        file.node.forEachChild { kinds.append("\($0.kind)"); return false }
        return kinds
    }
}

@Test func parsesStatements() throws {
    let kinds = try statementKinds("import a from 'a'; class B {} enum C { d } let e = <T,>(x: T) => x;")
    #expect(kinds == ["importDeclaration", "classDeclaration", "enumDeclaration", "variableStatement", "endOfFile"])
}

@Test func reportsSyntaxErrors() throws {
    #expect(try parse("let x = ;") { $0.diagnostics.map(\.message.code) } == [1109])
    #expect(try parse("const ok = 1;") { $0.diagnostics.count } == 0)
}

@Test func typesInJavaScriptAreErrors() throws {
    #expect(try parse("let x: number = 1;", as: "a.js") { $0.jsDiagnostics.map(\.message.code) } == [8010])
}

@Test func typedefBecomesDeclaration() throws {
    #expect(try statementKinds("/** @typedef {string} Name */\nlet x = 1;", as: "a.js").contains("jsTypeAliasDeclaration"))
}

@Test func parsesJSXAndNonASCIIText() throws {
    #expect(try parse("const é = <p title=\"ü\">héllo {1}</p>;", as: "a.tsx") { $0.diagnostics.count } == 0)
}

@Test func deepNestingFitsTheParserStack() throws {
    let code = String(repeating: "(", count: 5_000) + "1" + String(repeating: ")", count: 5_000)
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "deep.ts")
    try Data(code.utf8).write(to: file)
    let parsed = ParallelParser.parse([file.path], threads: 1)
    #expect(parsed[0]?.diagnostics.count == 0)
}
