import Darwin

/// Asks for the problems of every file of a project the way an editor does, for the command-line tool. The errors should be
/// those that checking the project finds.
package enum ProblemTool {
    /// The errors as a path, an offset, the number of the message and its first line. The times go to the error output.
    package static func errors(path: String, libraryDirectory: String) -> String? {
        let start = now
        guard let session = ProjectSession(path: path, libraryDirectory: libraryDirectory) else { return nil }
        fputs("loaded in \(now - start) ms\n", stderr)
        var lines: [String] = []
        for file in ProjectTool(path: path, threads: 0, libraryDirectory: libraryDirectory).files() where !file.contains("/node_modules/") && !file.hasPrefix(libraryDirectory) {
            guard let text = SourceText(path: file).map({ $0.string(0, $0.count) }) else { continue }
            let first = now
            let problems = session.problems(in: file) ?? []
            let edited = now
            session.setText(text + "\n", of: file)
            _ = session.problems(in: file)
            fputs("\(file)\t\(edited - first) ms\tafter an edit \(now - edited) ms\n", stderr)
            session.close(file)
            lines += problems.filter { $0.severity == .error }.map { "\(file)\t\($0.range.lowerBound)\tTS\($0.code)\t\($0.message.prefix { $0 != "\n" })\n" }
        }
        return lines.sorted().joined()
    }

    private static var now: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 10_000) / 100 }
}
