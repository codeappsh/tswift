/// An instruction in a comment at the top of a file, such as `/// <reference path="a.ts" />` or `@jsx h`.
struct Pragma: Sendable {
    enum Name: String, Sendable {
        case reference
        case tsCheck = "ts-check", tsNoCheck = "ts-nocheck"
        case jsx, jsxFrag = "jsxfrag", jsxImportSource = "jsximportsource", jsxRuntime = "jsxruntime"
    }

    struct Argument: Sendable {
        let value: String
        let range: TextRange
    }

    let name: Name
    let comment: TextRange
    var arguments: [String: Argument] = [:]
}

struct CheckJSDirective: Sendable {
    let isEnabled: Bool
    let range: TextRange
}

struct FileReference: Sendable {
    enum ResolutionMode: Sendable { case none, commonJS, esm }

    let fileName: String
    let range: TextRange
    var resolutionMode = ResolutionMode.none
    var preserve = false
}

extension Pragma {
    static func read(from source: SourceText) -> [Pragma] {
        // Most files start with code. Look before doing any work.
        let first = source.byte(0)
        guard first == 0x2F || first <= 0x20 || first == 0x23 || first >= 0x80 else { return [] }
        return Comments.leading(source, 0).flatMap { comment in
            let reader = PragmaReader(source: source, comment: comment.range)
            return comment.isMultiLine ? reader.readBlock() : reader.readLine()
        }
    }
}

private struct PragmaReader {
    let source: SourceText
    let comment: TextRange

    private func byte(_ pos: Int, _ end: Int) -> UInt8 { pos < end ? source.byte(pos) : 0 }

    private func skipBlanks(_ start: Int, _ end: Int) -> Int {
        var pos = start
        while pos < end, source.byte(pos) == 0x20 || source.byte(pos) == 0x09 { pos += 1 }
        return pos
    }

    private static func isBlank(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A }

    private func skipNonBlanks(_ start: Int, _ end: Int) -> Int {
        var pos = start
        while pos < end, !Self.isBlank(source.byte(pos)) { pos += 1 }
        return pos
    }

    private func name(_ start: Int, _ end: Int) -> String {
        var pos = start
        while pos < end, Char(source.byte(pos)).isASCIILetter || source.byte(pos) == UInt8(ascii: "-") { pos += 1 }
        return source.string(start, pos).lowercased()
    }

    // MARK: Line comments

    func readLine() -> [Pragma] {
        let end = comment.end
        var pos = comment.pos + 2
        let isTripleSlash = byte(pos, end) == UInt8(ascii: "/")
        if isTripleSlash { pos += 1 }
        pos = skipBlanks(pos, end)
        if isTripleSlash, byte(pos, end) == UInt8(ascii: "<") {
            guard name(pos + 1, end) == "reference" else { return [] }
            return [Pragma(name: .reference, comment: comment, arguments: readArguments(pos + 10, end))]
        }
        guard byte(pos, end) == UInt8(ascii: "@") else { return [] }
        guard let name = Pragma.Name(rawValue: name(pos + 1, end)), name == .tsCheck || name == .tsNoCheck else { return [] }
        return [Pragma(name: name, comment: comment)]
    }

    private func readArguments(_ start: Int, _ end: Int) -> [String: Pragma.Argument] {
        var arguments: [String: Pragma.Argument] = [:]
        var pos = start
        while true {
            pos = skipBlanks(pos, end)
            let name = name(pos, end)
            if name.isEmpty { return arguments }
            pos = skipBlanks(pos + name.utf8.count, end)
            guard byte(pos, end) == UInt8(ascii: "=") else { return arguments }
            pos = skipBlanks(pos + 1, end)
            let quote = byte(pos, end)
            guard quote == UInt8(ascii: "'") || quote == UInt8(ascii: "\"") else { return arguments }
            var close = pos + 1
            while close < end, source.byte(close) != quote { close += 1 }
            guard close < end else { return arguments }
            arguments[name] = Pragma.Argument(value: source.string(pos + 1, close), range: TextRange(pos + 1, close))
            pos = close + 1
        }
    }

    // MARK: Block comments

    /// Only the first `@` on a line counts, and everything after it on that line belongs to it.
    func readBlock() -> [Pragma] {
        var end = comment.end
        if end - 2 >= comment.pos, source.byte(end - 2) == 0x2A, source.byte(end - 1) == 0x2F { end -= 2 }
        var pragmas: [Pragma] = []
        var pos = comment.pos + 2
        while pos < end {
            guard source.byte(pos) == UInt8(ascii: "@") else { pos += 1; continue }
            let nameEnd = skipNonBlanks(pos + 1, end)
            if nameEnd == pos + 1 { pos += 1; continue }
            // Every name here starts with "jsx". Most tags do not, so do not make strings for them.
            if source.byte(pos + 1) | 0x20 == UInt8(ascii: "j"), source.byte(pos + 2) | 0x20 == UInt8(ascii: "s"),
               let name = Pragma.Name(rawValue: source.string(pos + 1, nameEnd).lowercased()),
               name != .reference, name != .tsCheck, name != .tsNoCheck {
                let start = skipBlanks(nameEnd, end)
                let stop = skipNonBlanks(start, end)
                if stop != start {
                    let argument = Pragma.Argument(value: source.string(start, stop), range: TextRange(start, stop))
                    pragmas.append(Pragma(name: name, comment: comment, arguments: ["factory": argument]))
                }
            }
            pos = min(Trivia.skipLine(source.start, source.count, pos), end)
        }
        return pragmas
    }
}
