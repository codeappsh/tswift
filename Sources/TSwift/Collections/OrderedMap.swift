/// A map that lists its values in the order their keys were first added.
struct OrderedMap<Key: MapKey, Value: SlotValue> {
    private var map = Map<Key, Value>.none

    static var none: OrderedMap { OrderedMap() }
    var values: Slice<Value> { map.values }

    mutating func set(_ key: Key, _ value: Value) {
        if map.isNone { map = .make() }
        map[key] = value
    }
}
