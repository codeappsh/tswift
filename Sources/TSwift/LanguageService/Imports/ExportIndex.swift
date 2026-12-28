/// A list of exports that can be searched by what somebody has typed of a name.
final class ExportIndex: Sendable {
    let exports: [ModuleExport]
    /// For each of them, the letters that words in its name start with, as bits. Most names are ruled out by that.
    private let initials: [UInt32]

    init(_ exports: [ModuleExport]) {
        self.exports = exports
        initials = exports.map { Self.initials(of: $0.name) }
    }

    /// The exports with a word that starts with the first letter of `typed`, and with the other letters somewhere after
    /// one another, all without regard to case. All of them if nothing is typed.
    func search(_ typed: String, _ body: (ModuleExport) -> Void) {
        let letters = Array(typed.lowercased().utf8)
        guard let first = letters.first else { return exports.forEach(body) }
        let wanted = Self.bit(of: first)
        for (index, initials) in initials.enumerated() where initials & wanted != 0 {
            if Self.contains(exports[index].name, letters) { body(exports[index]) }
        }
    }

    private static func contains(_ name: String, _ letters: [UInt8]) -> Bool {
        var next = 0
        for byte in name.utf8 {
            if lowercased(byte) == letters[next] {
                next += 1
                if next == letters.count { return true }
            }
        }
        // Outside of ASCII, the same letter can have other bytes.
        return !name.utf8.allSatisfy { $0 < 0x80 } && Array(name.lowercased().utf8).starts(with: letters)
    }

    // MARK: Words

    /// `parseURL` has the words `parse` and `URL`, `snake_case` has `snake` and `case`.
    private static func initials(of name: String) -> UInt32 {
        let bytes = Array(name.utf8)
        var initials = bytes.first.map(bit) ?? 0
        for index in bytes.indices.dropFirst() {
            let next = index + 1 < bytes.count ? bytes[index + 1] : 0
            if bytes[index] == UInt8(ascii: "_") {
                if next != 0, next != UInt8(ascii: "_") { initials |= bit(of: next) }
            } else if isUppercase(bytes[index]), isLowercase(bytes[index - 1]) || isLowercase(next) {
                initials |= bit(of: bytes[index])
            }
        }
        return initials
    }

    private static func isUppercase(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") }
    private static func isLowercase(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") }
    private static func lowercased(_ byte: UInt8) -> UInt8 { isUppercase(byte) ? byte | 0x20 : byte }

    /// One for each letter. The rest shares a few.
    private static func bit(of byte: UInt8) -> UInt32 {
        let byte = lowercased(byte)
        return 1 << (isLowercase(byte) ? UInt32(byte - UInt8(ascii: "a")) : 26 + UInt32(byte) % 6)
    }
}
