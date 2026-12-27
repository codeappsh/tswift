import Foundation

/// Turns Go's identifier range tables (which use strides) into plain sorted, merged ranges.
func emitUnicode(_ root: String) throws -> Output {
    let path = root + "/tsc/internal/stringutil/identifier_parts_generated.go"
    let source = try String(contentsOfFile: path, encoding: .utf8)
    var out = Output()
    out.line("/// Unicode identifier characters above ASCII, as first, last, first, last...")
    out.line("enum IdentifierRanges {")
    for (goName, name) in [("unicodeESNextIdentifierStart", "start"), ("unicodeESNextIdentifierPart", "part")] {
        let table = source.components(separatedBy: "var \(goName) = ")[1].components(separatedBy: "\nvar ")[0]
        let ranges = merged(readRanges(table))
        out.line("static let \(name): [UInt32] = [", indent: 1)
        for start in stride(from: 0, to: ranges.count, by: 6) {
            let row = ranges[start..<min(start + 6, ranges.count)]
            out.line(row.map { "0x\(String($0.lowerBound, radix: 16)), 0x\(String($0.upperBound, radix: 16))," }.joined(separator: " "), indent: 2)
        }
        out.line("]", indent: 1)
    }
    out.line("}")
    return out
}

private func readRanges(_ table: String) -> [ClosedRange<UInt32>] {
    let row = /\{0x([0-9A-F]+), 0x([0-9A-F]+), (\d+)\}/
    return table.matches(of: row).flatMap { match -> [ClosedRange<UInt32>] in
        let first = UInt32(match.1, radix: 16)!, last = UInt32(match.2, radix: 16)!, step = Int(match.3)!
        if step == 1 { return [first...last] }
        return stride(from: Int(first), through: Int(last), by: step).map { UInt32($0)...UInt32($0) }
    }
}

private func merged(_ ranges: [ClosedRange<UInt32>]) -> [ClosedRange<UInt32>] {
    var result: [ClosedRange<UInt32>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.upperBound >= 0x80 {
        if let last = result.last, range.lowerBound <= last.upperBound + 1 {
            result[result.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
        } else {
            result.append(range)
        }
    }
    return result
}
