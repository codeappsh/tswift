import Foundation
import Testing
@testable import TSwift

/// Binds code from a temporary file and hands the result to `body`.
private func bind<T>(_ code: String, as name: String = "a.ts", _ body: (SourceFile) -> T) throws -> T {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: name)
    try Data(code.utf8).write(to: file)
    let result = ParseTools.withFile(file.path, binds: true, body)
    return try #require(result)
}

private func errorCodes(_ code: String, as name: String = "a.ts") throws -> [Int] {
    try bind(code, as: name) { $0.bindDiagnostics.map { Int($0.message.code) } }
}

private func names(_ table: SymbolTable) -> [String] { table.map { $0.name.string } }

@Test func functionsAreDeclaredFirst() throws {
    #expect(try bind("let a = 1; function f() {} var b;") { names($0.node.locals) } == ["f", "a", "b"])
}

@Test func declarationsOfOneNameMerge() throws {
    let count = try bind("interface A { x: 1 } interface A { y: 2 }") { file in
        file.node.locals.map { $0.symbol.declarations.count }
    }
    #expect(count == [2])
}

@Test func modulesExportSymbols() throws {
    #expect(try bind("export const a = 1; const b = 2;") { names($0.node.symbol.exports) } == ["a"])
}

@Test func largeTablesFindEveryName() throws {
    let code = (0..<200).map { "let name\($0);" }.joined()
    let found = try bind(code) { file in file.node.locals.allSatisfy { file.node.locals[$0.name] == $0.symbol } }
    #expect(found)
}

@Test func reportsDuplicates() throws {
    #expect(try errorCodes("let a; let a;") == [2451, 2451])
    #expect(try errorCodes("class A {} type A = 1;") == [2300, 2300])
    #expect(try errorCodes("var a; var a;").isEmpty)
}

@Test func codeAfterReturnIsUnreachable() throws {
    let flags = try bind("function f() { return; g(); }") { file in
        var result: [Bool] = []
        file.node.forEachChild { node in
            if node.kind == .functionDeclaration {
                for statement in node.body.asBlock.statements { result.append(statement.flags.has(.unreachable)) }
            }
            return false
        }
        return result
    }
    #expect(flags == [false, true])
}
