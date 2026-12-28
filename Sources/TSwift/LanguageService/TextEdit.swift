/// A piece of a file to replace.
public struct TextEdit: Sendable, Equatable {
    /// Empty if there is only something to put in.
    public var range: Range<Int>
    public var text: String
}

extension [TextEdit] {
    mutating func insert(_ text: String, at place: Int) { append(TextEdit(range: place..<place, text: text)) }
    mutating func remove(_ range: Range<Int>) { append(TextEdit(range: range, text: "")) }

    /// In the order of the file, with one edit at most for each place. What was added first comes first.
    var inOrder: [TextEdit] {
        let sorted = enumerated().sorted { ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset) }.map(\.element)
        return sorted.reduce(into: []) { edits, edit in
            guard let last = edits.last, last.range.upperBound == edit.range.lowerBound else { return edits.append(edit) }
            edits[edits.count - 1] = TextEdit(range: last.range.lowerBound..<edit.range.upperBound, text: last.text + edit.text)
        }
    }
}
