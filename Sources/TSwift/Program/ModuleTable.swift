/// What the module names in one file refer to. Takes a third of the memory of a dictionary, and never changes.
struct ModuleTable: Sequence {
    typealias Element = (key: ProgramFile.ResolutionKey, value: ResolvedModule)

    /// In the order of the hashes of their keys, which is the same in every run.
    private let entries: [Element]

    init(_ modules: [ProgramFile.ResolutionKey: ResolvedModule] = [:]) {
        entries = modules.sorted { $0.key.fastHash < $1.key.fastHash }
    }

    var count: Int { entries.count }
    var values: some Sequence<ResolvedModule> { entries.lazy.map(\.value) }
    func makeIterator() -> IndexingIterator<[Element]> { entries.makeIterator() }

    subscript(_ key: ProgramFile.ResolutionKey) -> ResolvedModule? {
        let hash = key.fastHash
        var (low, high) = (0, entries.count)
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].key.fastHash < hash { low = middle + 1 } else { high = middle }
        }
        while low < entries.count, entries[low].key.fastHash == hash {
            if entries[low].key == key { return entries[low].value }
            low += 1
        }
        return nil
    }

    /// Whether the same names lead to the same files.
    func leadsToSame(as other: ModuleTable) -> Bool {
        entries.elementsEqual(other.entries) { $0.key == $1.key && $0.value.fileName == $1.value.fileName }
    }
}
