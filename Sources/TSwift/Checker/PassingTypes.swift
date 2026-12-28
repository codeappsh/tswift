/// The constituents of a type that inference has yet to look at. They only last for a moment.
///
/// Inference takes unions apart millions of times. New lists for that were a fifth of all memory in some projects.
struct PassingTypes {
    private(set) var types: Slice<Type>
    /// Whether the list was made here. Otherwise it belongs to a type.
    private var isOwn: Bool

    /// The constituents if this is the given kind of type, or else just the type.
    init(of type: Type, _ kind: TypeFlags) {
        isOwn = !type.flags.has(kind)
        types = isOwn ? .of(type) : type.types
    }

    /// No types yet.
    init() { (types, isOwn) = (.none, false) }

    mutating func insert(_ type: Type) {
        if types.contains(type) { return }
        if types.count == types.capacity { moveToOwn(capacity: max(types.count &* 2, 3)) }
        types.append(type)
    }

    mutating func remove(_ others: PassingTypes) {
        if others.types.isEmpty { return }
        let all = self
        types = Slice(capacity: types.count)
        isOwn = true
        for type in all.types where !others.types.contains(type) { types.append(type) }
        all.release()
    }

    /// Has to be called once, when the types are not needed any more.
    func release() { if isOwn { types.discard() } }

    private mutating func moveToOwn(capacity: Int) {
        let old = self
        types = Slice(capacity: capacity)
        types.append(contentsOf: old.types)
        isOwn = true
        old.release()
    }
}
