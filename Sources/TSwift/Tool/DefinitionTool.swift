import Darwin

/// Answers where names are defined, for the command-line tool. Comparing it with other language services needs nothing more
/// than text. Every line of the input is a place: the path of a file, a tab, and an offset in UTF-16 units.
package final class DefinitionTool {
    private let session: ProjectSession

    package init?(path: String, libraryDirectory: String) {
        guard let session = ProjectSession(path: path, libraryDirectory: libraryDirectory) else { return nil }
        self.session = session
    }

    /// How long it took, the name that was asked about, and then a path and a range for each place.
    package func answer(_ line: String) -> String {
        let parts = line.split(separator: "\t").map(String.init)
        guard parts.count == 2, let place = Int(parts[1]) else { return "error\tnot a place\n" }
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let list = session.definitions(in: parts[0], at: place)
        let time = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6
        func text(_ range: Range<Int>) -> String { "\(range.lowerBound)-\(range.upperBound)" }
        return ([String(time), list.map { text($0.word) } ?? "none"] + (list?.places.map { "\($0.path):\(text($0.range))" } ?? []))
            .joined(separator: "\t") + "\n"
    }
}
