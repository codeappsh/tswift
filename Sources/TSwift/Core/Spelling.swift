import Foundation

/// Finds the closest name to a misspelled one, or nil if none is close enough.
func spellingSuggestion(for name: String, among candidates: some Sequence<String>) -> String? {
    let wanted = Array(name.unicodeScalars)
    let allowedLengthDifference = max(2, Int(Double(wanted.count) * 0.34))
    // If the best result is worse than this, don't bother.
    var bestDistance = (Double(wanted.count) * 0.4).rounded(.down) + 0.9
    var best: String?
    for candidate in candidates where candidate != name && !candidate.isEmpty {
        if abs(candidate.utf8.count - wanted.count) > allowedLengthDifference { continue }
        // Very short names only count when they differ by case.
        if candidate.utf8.count < 3, candidate.lowercased() != name.lowercased() { continue }
        guard let distance = editDistance(wanted, Array(candidate.unicodeScalars), atMost: bestDistance) else { continue }
        if distance < bestDistance || best == nil || candidate < best! {
            bestDistance = min(distance, bestDistance)
            best = candidate
        }
    }
    return best
}

/// Levenshtein distance where a change of case costs 0.1 and any other substitution costs 2.
private func editDistance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], atMost limit: Double) -> Double? {
    let big = limit + 0.01
    var previous = (0...b.count).map(Double.init)
    var current = previous
    for i in 1..<(a.count + 1) {
        let first = max(Int((Double(i) - limit).rounded(.up)), 1)
        let last = min(Int((limit + Double(i)).rounded(.down)), b.count)
        var smallest = Double(i)
        current[0] = smallest
        for j in stride(from: 1, to: first, by: 1) { current[j] = big }
        for j in stride(from: first, through: last, by: 1) {
            if a[i - 1] == b[j - 1] {
                current[j] = previous[j - 1]
            } else {
                let sameLetter = a[i - 1].properties.lowercaseMapping == b[j - 1].properties.lowercaseMapping
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (sameLetter ? 0.1 : 2))
            }
            smallest = min(smallest, current[j])
        }
        for j in stride(from: last + 1, through: b.count, by: 1) { current[j] = big }
        if smallest > limit { return nil }
        swap(&previous, &current)
    }
    return previous[b.count] > limit ? nil : previous[b.count]
}

/// The candidate whose name is closest to `wanted`, if one is close enough. `order` decides between equals.
func spellingSuggestion<Candidate: Handle>(
    for wanted: Text, among candidates: Slice<Candidate>, name: (Candidate) -> Text, order: (Candidate, Candidate) -> Int,
    limit: Int = .max
) -> Candidate {
    if candidates.count > limit { return .none }
    let letters = Array(wanted.string.unicodeScalars)
    let largestDifference = max(2, Int(Double(letters.count) * 0.34))
    var bestDistance = (Double(letters.count) * 0.4).rounded(.down) + 0.9
    var best = Candidate.none
    for candidate in candidates {
        let text = name(candidate)
        if text.isEmpty || abs(text.count - letters.count) > largestDifference || text == wanted { continue }
        if text.count < 3, !text.equalsIgnoringCase(wanted) { continue }
        guard let distance = editDistance(letters, Array(text.string.unicodeScalars), atMost: bestDistance) else { continue }
        if distance < bestDistance || best.isNone || order(candidate, best) < 0 {
            bestDistance = distance
            best = candidate
        }
    }
    return best
}
