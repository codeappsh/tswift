import Foundation
import Testing
@testable import TSwift

/// A project in a temporary folder. In the text of a file, `‸` is the cursor.
final class Example {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString).path
    private var session: ProjectSession?

    init(_ files: [String: String], options: [String: String] = [:]) throws {
        let extra = options.map { ",\"\($0)\":\($1)" }.joined()
        let settings = #"{"compilerOptions":{"noLib":true,"strict":true,"jsx":"preserve","module":"esnext","moduleResolution":"bundler","types":[]\#(extra)}}"#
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

    func problems(_ text: String, in path: String) -> [Problem]? {
        session?.setText(text, of: "\(folder)/\(path)")
        return session?.problems(in: "\(folder)/\(path)")
    }

    /// The same once it is known what can be imported, which is found out in the background.
    func listWithImports(_ text: String, in path: String = "main.ts") throws -> CompletionList? {
        try #require(session).waitForImports()
        return try list(text, in: path)
    }

    func labels(_ text: String, in path: String = "main.ts") throws -> [String] {
        try list(text, in: path)?.items.map(\.label).sorted() ?? []
    }

    /// The file after somebody picks a name at the cursor.
    func pick(_ name: String, _ text: String, in path: String) throws -> String {
        let session = try #require(session)
        let list = try #require(try listWithImports(text, in: path))
        let item = try #require(list.items.first { $0.label == name && ($0.needsEdits || $0.insertText != nil) })
        var units = Array(text.replacing("‸", with: "").utf16)
        let word = TextEdit(range: item.replacement ?? list.word, text: item.insertText ?? item.label)
        for edit in ([word] + session.edits(for: item, in: "\(folder)/\(path)").reversed()) {
            units.replaceSubrange(edit.range, with: Array(edit.text.utf16))
        }
        return String(decoding: units, as: UTF16.self)
    }
}
