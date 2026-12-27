/// Looks for the properties of one type by many names, as when comparing it to a type with hundreds of
/// optional properties. Most names are not there, which the filters of the symbol tables tell at once.
struct PropertySearch {
    private let checker: Checker
    private let type: Type
    /// The names there may be, once that is known. Before that, any.
    private var filter = UInt64.max
    private var isReady = false

    init(_ type: Type, _ checker: Checker) {
        self.type = type
        self.checker = checker
    }

    /// The same as `getPropertyOfType`.
    @inline(__always)
    mutating func property(_ name: Text) -> Symbol {
        if !isReady { prepare() }
        return filter & SymbolTable.filterBit(name) == 0 ? .none : checker.getPropertyOfType(type, name)
    }

    /// Only object types that can be resolved now have all their names in tables.
    private mutating func prepare() {
        let object = checker.getReducedApparentType(type)
        guard object.flags.has(.object) else {
            isReady = true
            return
        }
        if !object.objectFlags.has(.membersResolved), !checker.resolvingObjectTypeStack.isEmpty { return }
        let resolved = checker.resolveStructuredTypeMembers(object)
        filter = checker.memberFilter(of: resolved) | checker.memberFilter(of: checker.globalObjectType)
        if object == checker.anyFunctionType {
            filter |= checker.memberFilter(of: checker.globalFunctionType)
        } else if !resolved.callSignatures.isEmpty {
            filter |= checker.memberFilter(of: checker.globalCallableFunctionType)
        } else if !resolved.constructSignatures.isEmpty {
            filter |= checker.memberFilter(of: checker.globalNewableFunctionType)
        }
        isReady = true
    }
}

extension Checker {
    fileprivate func memberFilter(of type: Type) -> UInt64 {
        guard type.flags.has(.object) else { return 0 }
        let type = resolveStructuredTypeMembers(type)
        return (type.members.exists ? type.members : type.lazyState.layout.members).filter
    }

    /// Calls the body with each property of the target that the source also has, until it returns false.
    /// Properties that a reference has not made yet stay unmade if the source lacks them.
    func forEachCommonProperty(
        _ source: Type, _ target: Type, without excluded: HandleSet<Text>, _ body: (_ source: Symbol, _ target: Symbol) -> Bool
    ) {
        var search = PropertySearch(source, self)
        let object = getReducedApparentType(target)
        let lazy = object.flags.has(.object) ? resolveStructuredTypeMembers(object).lazyState : .none
        guard lazy.exists, !lazy.propertiesResolved else {
            for property in getPropertiesOfType(target) where excluded.isEmpty || !excluded.contains(property.name) {
                let found = search.property(property.name)
                if found.exists, !body(found, property) { return }
            }
            return
        }
        let members = lazy.layout.members
        for index in 0..<members.count {
            let name = members.name(at: index)
            if !excluded.isEmpty, excluded.contains(name) { continue }
            let found = search.property(name)
            if found.exists, !body(found, property(at: index, of: object)) { return }
        }
    }
}
