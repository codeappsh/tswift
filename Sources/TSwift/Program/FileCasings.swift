/// Finds files that are in a program twice because their path is written with other capitals somewhere.
/// The first way to write it counts, and its file stands for the others.
struct FileCasings {
    private let reports: Bool
    /// By the hash of their paths without regard to capitals.
    private var files: [UInt64: ProgramFile] = [:]
    /// By the numbers of the files that are written differently, how that is and what stands for them.
    private var copies: [Int: (path: String, first: ProgramFile)] = [:]
    /// Problems that belong to no import.
    private(set) var diagnostics: [Diagnostic] = []

    init(reports: Bool) { self.reports = reports }

    /// The file that stands for this one. Nothing if it is the first with its path.
    mutating func first(for file: ProgramFile, _ number: Int) -> ProgramFile? {
        let hash = Self.hash(file.path)
        guard let first = files[hash] else {
            files[hash] = file
            return nil
        }
        guard first.path != file.path, first.path.lowercased() == file.path.lowercased() else { return nil }
        copies[number] = (file.path, first)
        return first
    }

    /// Reports how something refers to the file, if that differs from how it is written elsewhere.
    mutating func reportCopy(_ number: Int, from importer: ProgramFile?) {
        guard reports, let (path, first) = copies[number] else { return }
        let message = Message.file_name_0_differs_from_already_included_file_name_1_only_in_casing
        if let importer {
            _ = importer.report(message, [path, first.path], whereItRefersTo: path)
        } else if first.importer?.report(.already_included_file_name_0_differs_from_file_name_1_only_in_casing, [first.path, path],
                                         whereItRefersTo: first.path) != true {
            diagnostics.append(Diagnostic(message, TextRange(0, 0), [path, first.path]))
        }
    }

    /// Takes eight bytes at a time, with the bit set that tells small letters from capitals.
    private static func hash(_ path: String) -> UInt64 {
        var path = path
        return path.withUTF8 { bytes in
            let bytes = UnsafeRawBufferPointer(bytes)
            var state = UInt64(truncatingIfNeeded: bytes.count)
            var at = 0
            while at &+ 8 <= bytes.count {
                let word = bytes.loadUnaligned(fromByteOffset: at, as: UInt64.self) | 0x2020_2020_2020_2020
                state = TextHash.mix(word ^ state, 0xe703_7ed1_a0b4_28db)
                at &+= 8
            }
            var rest: UInt64 = 0
            while at < bytes.count {
                rest = rest << 8 | UInt64(bytes[at] | 0x20)
                at &+= 1
            }
            return TextHash.mix(rest ^ state, 0x8ebc_6af0_9c88_c6e3)
        }
    }
}
