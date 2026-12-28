import Darwin

/// Answers what can be typed at places in a project, for the command-line tool. Comparing it with other language
/// services needs nothing more than text.
///
/// Every line of the input is a place: the path of a file, a tab, and where in it. With another tab and some text, that
/// text is put in there first, and the place is its end. A line that starts with `=` has a path, a tab and the whole text
/// that the file has from then on. One with `!`, a path, a name and where to import it from asks what else changes when that
/// item of the last list is picked. Backslashes start `\n`, `\t` and `\\`.
package final class CompletionTool {
    private let session: ProjectSession
    private var texts: [String: String] = [:]
    private var items: [CompletionItem] = []

    package init?(path: String, libraryDirectory: String) {
        guard let session = ProjectSession(path: path, libraryDirectory: libraryDirectory) else { return nil }
        self.session = session
        session.waitForImports()
    }

    /// One line for each item, after a line that says how long it took.
    package func answer(_ line: String) -> String {
        if line.hasPrefix("=") {
            let parts = line.dropFirst().split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { texts[String(parts[0])] = Self.unescaped(String(parts[1])) }
            return ""
        }
        if line.hasPrefix("!") { return edits(line.dropFirst().split(separator: "\t", omittingEmptySubsequences: false).map(String.init)) }
        let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let place = Int(parts[1]) else { return "error\tnot a place\n" }
        let path = parts[0]
        guard let original = texts[path] ?? SourceText(path: path).map({ $0.string(0, $0.count) }) else { return "error\tcannot read \(path)\n" }
        texts[path] = original
        let typed = parts.count == 3 ? Self.unescaped(parts[2]) : ""
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let at = original.utf16.index(original.startIndex, offsetBy: min(place, original.utf16.count))
        session.setText(original[..<at] + typed + original[at...], of: path)
        let edited = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let list = session.completions(in: path, at: place + typed.utf16.count)
        let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        items = list?.items ?? []
        let word = list.map { "\($0.word.lowerBound)-\($0.word.upperBound)" } ?? "none"
        let times = "\(Double(edited - start) / 1e6)\t\(Double(end - edited) / 1e6)"
        return "list\t\(items.count)\t\(word)\t\(list?.allowsNewNames == true)\t\(times)\n" + items.map(Self.line).joined()
    }

    private func edits(_ parts: [String]) -> String {
        guard parts.count == 3, let item = items.first(where: { $0.label == parts[1] && ($0.importPath ?? "") == parts[2] }) else {
            return "error\tno such item\n"
        }
        let edits = session.edits(for: item, in: parts[0])
        return "edits\t\(edits.count)\n" + edits.map { "\($0.range.lowerBound)-\($0.range.upperBound)\t\(Self.escaped($0.text))\n" }.joined()
    }

    private static func line(_ item: CompletionItem) -> String {
        let replacement = item.replacement.map { "\($0.lowerBound)-\($0.upperBound)" } ?? ""
        let fields = [item.label, item.sortText, String(item.kind.rawValue), item.insertText ?? "", item.filterText ?? "", replacement,
                      item.isRecommended ? "recommended" : "", item.importPath ?? ""]
        return fields.map { escaped($0) }.joined(separator: "\t") + "\n"
    }

    private static func escaped(_ text: String) -> String {
        text.contains { $0 == "\n" || $0 == "\t" || $0 == "\\" }
            ? text.flatMap { $0 == "\n" ? "\\n" : $0 == "\t" ? "\\t" : $0 == "\\" ? "\\\\" : String($0) }.map(String.init).joined() : text
    }

    private static func unescaped(_ text: String) -> String {
        var (result, isEscape) = ("", false)
        for character in text {
            if isEscape {
                result.append(character == "n" ? "\n" : character == "t" ? "\t" : character)
                isEscape = false
            } else if character == "\\" { isEscape = true } else { result.append(character) }
        }
        return result
    }
}
