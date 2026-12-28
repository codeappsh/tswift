/// Which of a few unions each type is in. Asking this is faster than searching every union in turn, as finding a place
/// in a union takes several comparisons by name.
struct UnionMembers {
    /// A bit for each union.
    typealias Unions = UInt32

    static let limit = Unions.bitWidth

    /// All unions there are.
    let all: Unions
    private let unions = Map<Type, Unions>.make()

    init(_ types: Slice<Type>) {
        all = .max >> (Self.limit - types.count)
        for (number, union) in types.enumerated() {
            for type in union.types { unions[type] |= 1 << number }
        }
    }

    /// Those that a type itself is in.
    @inline(__always) func unions(with type: Type) -> Unions { unions[type] }

    /// Whether no union before this one has the type.
    @inline(__always) func isFirst(_ number: Int, with type: Type) -> Bool { unions[type] & (1 << number - 1) == 0 }

    func discard() { unions.discard() }
}
