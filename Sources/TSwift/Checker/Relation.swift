/// One way that types can relate, such as being assignable, with every pair that was settled so far.
struct Relation: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }

    /// A relation about which nothing is known yet.
    init() { raw = Map<TypeKey, RelationComparisonResult>.make().raw }

    private var results: Map<TypeKey, RelationComparisonResult> { Map(raw: raw) }

    func get(_ key: TypeKey) -> RelationComparisonResult { results[key] }
    func set(_ key: TypeKey, _ result: RelationComparisonResult) { results[key] = result }
    func size() -> Int { results.count }
}
