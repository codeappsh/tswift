/// A map for values that do not fit in one slot. Copies are the same table. Only for what is rare.
struct Table<Key: MapKey, Value> {
    private final class Storage {
        var positions: [UInt64: Int] = [:]
        var entries: [(key: Key, value: Value)?] = []
    }
    private var storage: Storage?

    static var none: Table { Table(storage: nil) }
    static func make() -> Table { Table(storage: Storage()) }

    private init(storage: Storage?) { self.storage = storage }

    init(_ pairs: [(Key, Value)]) {
        storage = Storage()
        for (key, value) in pairs { self[key] = value }
    }

    var isNone: Bool { storage == nil }
    var exists: Bool { storage != nil }
    var count: Int { storage?.positions.count ?? 0 }
    var isEmpty: Bool { count == 0 }

    subscript(_ key: Key) -> Value? {
        get { storage?.positions[key.keyBits].flatMap { storage!.entries[$0]?.value } }
        nonmutating set {
            guard let storage else { fatalError("Assignment to a table that was never made") }
            guard let newValue else { remove(key); return }
            if let position = storage.positions[key.keyBits] {
                storage.entries[position] = (key, newValue)
            } else {
                storage.positions[key.keyBits] = storage.entries.count
                storage.entries.append((key, newValue))
            }
        }
    }

    func lookup(_ key: Key) -> (Value?, Bool) { let value = self[key]; return (value, value != nil) }
    func removeAll() { storage?.positions.removeAll(); storage?.entries.removeAll() }

    func has(_ key: Key) -> Bool { storage?.positions[key.keyBits] != nil }

    func remove(_ key: Key) {
        guard let storage, let position = storage.positions.removeValue(forKey: key.keyBits) else { return }
        storage.entries[position] = nil
    }
}

extension Table: Sequence {
    func makeIterator() -> AnyIterator<(Key, Value)> {
        var position = 0
        return AnyIterator {
            while let storage, position < storage.entries.count {
                defer { position += 1 }
                if let entry = storage.entries[position] { return (entry.key, entry.value) }
            }
            return nil
        }
    }
}

/// Arrays of what does not fit in a slot answer to the same names as slices.
extension Array {
    static var none: [Element] { [] }
    @inline(__always) var isNone: Bool { isEmpty }
    @inline(__always) var exists: Bool { !isEmpty }
}

extension Array {
    var emptied: [Element] { [] }
    static func of(_ elements: Element...) -> [Element] { elements }
    func appending(_ element: Element) -> [Element] { self + [element] }
    func some(_ test: (Element) -> Bool) -> Bool { contains(where: test) }
    func every(_ test: (Element) -> Bool) -> Bool { allSatisfy(test) }
    func slice(_ from: Int, _ to: Int) -> [Element] { Array(self[from..<to]) }
    func find(_ test: (Element) -> Bool) -> Element? { first(where: test) }
    func mapped<Result>(_ transform: (Element) -> Result) -> [Result] { map(transform) }
}
