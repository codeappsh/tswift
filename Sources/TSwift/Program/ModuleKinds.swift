/// The option names of tsc and their values, for what decides how files refer to each other.
extension ModuleKind: Comparable {
    static func < (a: Self, b: Self) -> Bool { a.raw < b.raw }
}
extension ModuleResolutionKind: Comparable {
    static func < (a: Self, b: Self) -> Bool { a.raw < b.raw }
}
