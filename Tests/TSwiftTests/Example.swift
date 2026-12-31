import Foundation
import Testing
@testable import TSwift

/// A project in a temporary folder. In the text of a file, `‸` is the cursor.
final class Example {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString).path
    private var session: ProjectSession?
    /// What was typed, by path.
    private var texts: [String: String] = [:]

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

    /// What is put behind the name at the cursor to call it.
    func call(_ text: String, in path: String = "main.ts") throws -> String? {
        let parts = text.split(separator: "‸", maxSplits: 1, omittingEmptySubsequences: false)
        let session = try #require(session)
        session.setText(parts.joined(), of: "\(folder)/\(path)")
        return session.call(in: "\(folder)/\(path)", at: parts[0].utf16.count)
    }

    func problems(_ text: String, in path: String) -> [Problem]? {
        texts["\(folder)/\(path)"] = text
        session?.setText(text, of: "\(folder)/\(path)")
        return session?.problems(in: "\(folder)/\(path)")
    }

    func definitionList(_ text: String, in path: String = "main.ts") throws -> DefinitionList? {
        let parts = text.split(separator: "‸", maxSplits: 1, omittingEmptySubsequences: false)
        let session = try #require(session)
        texts["\(folder)/\(path)"] = parts.joined()
        session.setText(parts.joined(), of: "\(folder)/\(path)")
        return session.definitions(in: "\(folder)/\(path)", at: parts[0].utf16.count)
    }

    /// Where the name at the cursor is defined: the file, the line, and what is there.
    func definitions(_ text: String, in path: String = "main.ts") throws -> [String] {
        try definitionList(text, in: path)?.places.map { place in
            let units = Array(try texts[place.path]?.utf16 ?? String(contentsOfFile: place.path, encoding: .utf8).utf16)
            let line = units[..<place.range.lowerBound].count { $0 == 10 } + 1
            // Files of packages have the path that the temporary folder really has.
            let name = place.path.dropFirst((place.path.hasPrefix("/private") ? 8 : 0) + folder.count + 1)
            return "\(name):\(line) \(String(decoding: units[place.range], as: UTF16.self))"
        } ?? []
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
