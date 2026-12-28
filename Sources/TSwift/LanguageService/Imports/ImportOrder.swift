/// How the author of a file sorts names. Found out from what is there, as there is no setting for it.
struct NameOrder {
    let ignoresCase: Bool
    static let all = [NameOrder(ignoresCase: true), NameOrder(ignoresCase: false)]

    /// Below zero if the first name comes first.
    func compare(_ first: String, _ second: String) -> Int {
        let (first, second) = ignoresCase ? (first.lowercased(), second.lowercased()) : (first, second)
        if first == second { return 0 }
        return first.utf8.lexicographicallyPrecedes(second.utf8) ? -1 : 1
    }

    /// The order that fits best, and whether everything is sorted by it.
    static func detect(in lists: [[String]]) -> (order: NameOrder, isSorted: Bool) {
        let mistakes = all.map { order in lists.reduce(0) { $0 + $1.mistakes(order.compare) } }
        return mistakes[1] < mistakes[0] ? (all[1], mistakes[1] == 0) : (all[0], mistakes[0] == 0)
    }
}

/// How the author sorts the names between the braces of an import.
struct SpecifierOrder {
    /// Where names with `type` in front of them go.
    enum Types: CaseIterable { case last, inline, first }

    struct Name {
        let text: String
        let isTypeOnly: Bool
    }

    var names = NameOrder(ignoresCase: true)
    var types = Types.last

    func compare(_ first: Name, _ second: Name) -> Int {
        if first.isTypeOnly != second.isTypeOnly, types != .inline { return first.isTypeOnly == (types == .first) ? -1 : 1 }
        return names.compare(first.text, second.text)
    }

    /// Nothing if there are no names to go by.
    static func detect(in lists: [[Name]]) -> (order: SpecifierOrder, isSorted: Bool)? {
        let lists = lists.filter { !$0.isEmpty }
        if lists.isEmpty { return nil }
        guard lists.contains(where: { list in list.contains(where: \.isTypeOnly) && list.contains { !$0.isTypeOnly } }) else {
            let (names, isSorted) = NameOrder.detect(in: lists.map { $0.map(\.text) })
            return (SpecifierOrder(names: names), isSorted)
        }
        let orders = Types.allCases.flatMap { types in NameOrder.all.map { SpecifierOrder(names: $0, types: types) } }
        let counted = orders.map { order in (order: order, mistakes: lists.reduce(0) { $0 + $1.mistakes(order.compare) }) }
        // The first of the best.
        let best = counted.dropFirst().reduce(counted[0]) { $1.mistakes < $0.mistakes ? $1 : $0 }
        return (best.order, best.mistakes == 0)
    }
}

/// What the place of a whole statement among other imports depends on.
struct ImportSortKey {
    enum Form: Int { case sideEffect, typeOnly, namespace, `default`, named, importEquals, require }

    let path: String
    let form: Form

    static func compare(_ first: ImportSortKey, _ second: ImportSortKey, _ order: NameOrder) -> Int {
        // Own files come after packages, and what has no path comes last.
        if first.path.isEmpty != second.path.isEmpty { return first.path.isEmpty ? 1 : -1 }
        let isRelative = [first, second].map { isExternalModuleNameRelative(Text($0.path)) }
        if isRelative[0] != isRelative[1] { return isRelative[0] ? 1 : -1 }
        let names = order.compare(first.path, second.path)
        return names != 0 ? names : first.form.rawValue - second.form.rawValue
    }
}

extension Array {
    /// How many elements are followed by one that should come before them.
    fileprivate func mistakes(_ compare: (Element, Element) -> Int) -> Int {
        zip(self, dropFirst()).count { compare($0, $1) > 0 }
    }

    /// Where to put a new element into a sorted list.
    func insertionIndex(of new: Element, _ compare: (Element, Element) -> Int) -> Int {
        var (low, high) = (0, count - 1)
        while low <= high {
            let middle = low + (high - low) / 2
            let order = compare(self[middle], new)
            if order == 0 { return middle }
            if order < 0 { low = middle + 1 } else { high = middle - 1 }
        }
        return low
    }
}
