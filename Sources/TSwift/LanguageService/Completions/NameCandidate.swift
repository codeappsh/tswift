/// A symbol that could be suggested, and how it got into the list.
struct NameCandidate {
    struct Origin: OptionSet {
        let rawValue: UInt8
        /// A member of `this`, which has to be written in front.
        static let this = Origin(rawValue: 1 << 0)
        /// The name of a member such as `[Symbol.iterator]`, which goes into brackets.
        static let bracketed = Origin(rawValue: 1 << 1)
        /// A member of what a promise gives, which needs an `await`.
        static let promise = Origin(rawValue: 1 << 2)
        /// A member of something that can be missing, which needs a `?.`.
        static let nullable = Origin(rawValue: 1 << 3)
        /// A value that is only imported as a type so far.
        static let typeOnlyImport = Origin(rawValue: 1 << 4)
        /// A class member whose name is an expression in brackets.
        static let computedName = Origin(rawValue: 1 << 5)
    }

    let symbol: Symbol
    var rank = CompletionItem.Rank.normal
    var origin: Origin = []
}

/// What kind of names a list is made of.
enum CandidateGroup { case none, objectProperty, global, propertyAccess, member, string }
