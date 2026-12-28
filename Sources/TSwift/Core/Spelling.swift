/// Finds the closest name to a misspelled one, or nil if none is close enough.
func spellingSuggestion(for name: String, among candidates: some Sequence<String>) -> String? {
    var distance = EditDistance(from: name)
    let length = distance.count
    let allowedLengthDifference = max(2, Int(Double(length) * 0.34))
    // If the best result is worse than this, don't bother.
    var bestDistance = (Double(length) * 0.4).rounded(.down) + 0.9
    var best: String?
    for candidate in candidates where candidate != name && !candidate.isEmpty {
        if abs(candidate.utf8.count - length) > allowedLengthDifference { continue }
        // Very short names only count when they differ by case.
        if candidate.utf8.count < 3, candidate.lowercased() != name.lowercased() { continue }
        guard let found = distance(to: candidate, atMost: bestDistance) else { continue }
        if found < bestDistance || best == nil || candidate < best! {
            bestDistance = min(found, bestDistance)
            best = candidate
        }
    }
    return best
}

/// Measures how far names are from a misspelled one. Keeps its lists, as there can be thousands of names.
private struct EditDistance {
    private let wanted: Letters
    private var other = Letters()
    private var previous: [Double] = []
    private var current: [Double] = []

    /// The letters of a name, and what they are in lower case.
    private struct Letters {
        var exact: [UInt32] = []
        var lower: [UInt32] = []

        mutating func set(_ text: String) {
            exact.removeAll(keepingCapacity: true)
            lower.removeAll(keepingCapacity: true)
            for letter in text.unicodeScalars {
                exact.append(letter.value)
                lower.append(Self.lower(letter))
            }
        }

        private static func lower(_ letter: Unicode.Scalar) -> UInt32 {
            if letter.isASCII { return letter.value &- 0x41 < 26 ? letter.value | 0x20 : letter.value }
            let mapped = letter.properties.lowercaseMapping.unicodeScalars
            // The one letter that turns into two is like no other.
            return mapped.count == 1 ? mapped.first!.value : letter.value
        }
    }

    var count: Int { wanted.exact.count }

    init(from name: String) {
        var letters = Letters()
        letters.set(name)
        wanted = letters
    }

    /// Levenshtein distance where a change of case costs 0.1 and any other substitution costs 2. Nothing beyond the limit.
    mutating func callAsFunction(to name: String, atMost limit: Double) -> Double? {
        other.set(name)
        let (count, otherCount) = (count, other.exact.count)
        let big = limit + 0.01
        previous.removeAll(keepingCapacity: true)
        for j in 0...otherCount { previous.append(Double(j)) }
        current = previous
        for i in 1..<(count + 1) {
            let first = max(Int((Double(i) - limit).rounded(.up)), 1)
            let last = min(Int((limit + Double(i)).rounded(.down)), otherCount)
            let (exact, lower) = (wanted.exact[i - 1], wanted.lower[i - 1])
            var smallest = Double(i)
            current[0] = smallest
            for j in stride(from: 1, to: first, by: 1) { current[j] = big }
            for j in stride(from: first, through: last, by: 1) {
                if exact == other.exact[j - 1] {
                    current[j] = previous[j - 1]
                } else {
                    let substitution = lower == other.lower[j - 1] ? 0.1 : 2
                    current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + substitution)
                }
                smallest = min(smallest, current[j])
            }
            for j in stride(from: last + 1, through: otherCount, by: 1) { current[j] = big }
            if smallest > limit { return nil }
            swap(&previous, &current)
        }
        return previous[otherCount] > limit ? nil : previous[otherCount]
    }
}

/// The candidate whose name is closest to `wanted`, if one is close enough. `order` decides between equals.
func spellingSuggestion<Candidate: Handle>(
    for wanted: Text, among candidates: Slice<Candidate>, name: (Candidate) -> Text, order: (Candidate, Candidate) -> Int,
    limit: Int = .max
) -> Candidate {
    if candidates.count > limit { return .none }
    var distance = EditDistance(from: wanted.string)
    let length = distance.count
    let largestDifference = max(2, Int(Double(length) * 0.34))
    var bestDistance = (Double(length) * 0.4).rounded(.down) + 0.9
    var best = Candidate.none
    for candidate in candidates {
        let text = name(candidate)
        if text.isEmpty || abs(text.count - length) > largestDifference || text == wanted { continue }
        if text.count < 3, !text.equalsIgnoringCase(wanted) { continue }
        guard let found = distance(to: text.string, atMost: bestDistance) else { continue }
        if found < bestDistance || best.isNone || order(candidate, best) < 0 {
            bestDistance = found
            best = candidate
        }
    }
    return best
}
