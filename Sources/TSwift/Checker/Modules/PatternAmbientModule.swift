/// `declare module "*.css"`: says what every module with a name like that holds.
struct PatternAmbientModule: Handle {
    var raw: UInt32

    @inline(__always) var pattern: ModuleNamePattern { ModuleNamePattern(text: Text(raw: Heap.load(raw, 0))) }
    @inline(__always) var symbol: Symbol {
        get { Symbol(raw: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.raw) }
    }

    static func make(pattern: ModuleNamePattern, symbol: Symbol) -> PatternAmbientModule {
        let module = PatternAmbientModule(raw: CurrentArena.allocate(slots: 2))
        Heap.store(module.raw, 0, pattern.text.raw)
        Heap.store(module.raw, 1, symbol.raw)
        return module
    }
}

/// A name with one star, which stands for anything.
struct ModuleNamePattern {
    let text: Text

    var starIndex: Int { text.index(of: UInt8(ascii: "*")) }

    func matches(_ name: Text) -> Bool {
        let star = starIndex
        if star < 0 { return text == name }
        return name.count >= text.count - 1 && name.hasPrefix(text.prefix(star)) && name.hasSuffix(text.dropFirst(star + 1))
    }
}

/// The module whose pattern has the most before its star, among those that match.
func findBestPatternMatch(_ modules: Slice<PatternAmbientModule>, _ name: Text) -> PatternAmbientModule {
    var best = PatternAmbientModule.none
    var longest = -1
    for module in modules where module.pattern.starIndex > longest && module.pattern.matches(name) {
        best = module
        longest = module.pattern.starIndex
    }
    return best
}
