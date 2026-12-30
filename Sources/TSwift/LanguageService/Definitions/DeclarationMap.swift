/// Leads from a declaration file to the code it was made from, for packages that come with a `.d.ts.map`.
struct DeclarationMap {
    private struct Mapping {
        let line: Int
        let column: Int
        let source: Int
        let sourceLine: Int
        let sourceColumn: Int
    }

    /// In the order of the declaration file.
    private let mappings: [Mapping]
    private let sources: [String]
    private let lines: LineMap
    private let text: SourceText

    /// Nothing if the file doesn't name a map, or if that can't be read.
    init?(for path: String, _ text: SourceText, _ files: some FileSystem) {
        guard let name = Self.name(in: text), !name.hasPrefix("data:") else { return nil }
        let mapPath = Path.join(Path.directory(of: path), name)
        guard let map = files.read(mapPath).flatMap({ JSONReader.read($0.string(0, $0.count)) }),
              let encoded = map["mappings"]?.string, let sources = map["sources"]?.array else { return nil }
        var root = map["sourceRoot"]?.string ?? ""
        if !root.isEmpty, !root.hasSuffix("/") { root += "/" }
        self.sources = sources.map { Path.join(Path.directory(of: mapPath), root + ($0.string ?? "")) }
        mappings = Self.decode(encoded)
        (self.text, lines) = (text, LineMap(text))
    }

    /// The name of the map is in a comment in the last line that has anything.
    private static func name(in text: SourceText) -> String? {
        var end = text.count
        while end > 0, text[end - 1] <= 0x20 { end -= 1 }
        var start = end
        while start > 0, !text[start - 1].isLineBreak { start -= 1 }
        let mark = "//# sourceMappingURL="
        let line = text.string(start, end)
        return line.hasPrefix(mark) ? String(line.dropFirst(mark.count)) : nil
    }

    /// The same place in the code, if that is there. All places are in bytes.
    func original(of definition: Definition, _ files: some FileSystem) -> Definition? {
        let (line, column) = lines.position(definition.range.lowerBound, in: text)
        var (low, high) = (0, mappings.count)
        while low < high {
            let middle = (low + high) / 2
            if (mappings[middle].line, mappings[middle].column) <= (line, column) { low = middle + 1 } else { high = middle }
        }
        guard low > 0, case let mapping = mappings[low - 1], sources.indices.contains(mapping.source),
              let source = files.read(sources[mapping.source]) else { return nil }
        let starts = LineMap(source).starts
        guard starts.indices.contains(mapping.sourceLine) else { return nil }
        let first = starts[mapping.sourceLine]
        let end = mapping.sourceLine + 1 < starts.count ? starts[mapping.sourceLine + 1] : source.count
        var (start, units) = (first, 0)
        while start < end, units < mapping.sourceColumn {
            let character = source.decoded(at: start)
            units += character.size == 4 ? 2 : 1
            start += character.size
        }
        return Definition(path: sources[mapping.source], range: start..<min(source.count, start + definition.range.count))
    }

    // MARK: Reading

    /// Numbers in base 64, each as the difference to the last one of its kind. `;` starts a line and `,` ends a mapping.
    private static func decode(_ text: String) -> [Mapping] {
        var mappings: [Mapping] = []
        var (line, column, source, sourceLine, sourceColumn) = (0, 0, 0, 0, 0)
        var fields: [Int] = []
        var (value, shift) = (0, 0)
        func finish() {
            defer { fields.removeAll(keepingCapacity: true) }
            guard let first = fields.first else { return }
            column += first
            guard fields.count >= 4 else { return }
            source += fields[1]
            sourceLine += fields[2]
            sourceColumn += fields[3]
            mappings.append(Mapping(line: line, column: column, source: source, sourceLine: sourceLine, sourceColumn: sourceColumn))
        }
        for byte in text.utf8 {
            if byte == UInt8(ascii: ",") { finish(); continue }
            if byte == UInt8(ascii: ";") {
                finish()
                (line, column) = (line + 1, 0)
                continue
            }
            guard let digit = digit(byte), shift < 60 else { return mappings }
            value |= (digit & 31) << shift
            shift += 5
            if digit & 32 != 0 { continue }
            fields.append(value & 1 == 0 ? value >> 1 : -(value >> 1))
            (value, shift) = (0, 0)
        }
        finish()
        return mappings
    }

    private static func digit(_ byte: UInt8) -> Int? {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): Int(byte) - 65
        case UInt8(ascii: "a")...UInt8(ascii: "z"): Int(byte) - 71
        case UInt8(ascii: "0")...UInt8(ascii: "9"): Int(byte) + 4
        case UInt8(ascii: "+"): 62
        case UInt8(ascii: "/"): 63
        default: nil
        }
    }
}
