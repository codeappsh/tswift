/// Tells when types are instances of one type nested in itself, which could go on for ever.
///
/// The question comes up for every pair of types that are compared, against all types they are nested in. So
/// each type keeps its identity in front of its record, and an intersection those of all its parts.
extension Type {
    fileprivate var knownIdentity: UInt32 {
        @inline(__always) get { Heap.load(raw &- 1, 0) }
        nonmutating set { Heap.store(raw &- 1, 0, newValue) }
    }

    fileprivate var partIdentities: Slice<Int> {
        get { Slice<Int>(slot: Heap.load(raw &- 2, 0)) }
        nonmutating set { Heap.store(raw &- 2, 0, newValue.slot) }
    }
}

extension Checker {
    /// Stands for the identities of all parts of an intersection. No record is there.
    private static var severalIdentities: UInt32 { 1 }

    /// Whether `maxDepth` types with the identity of `t` are on the stack, each newer than the one before.
    func isDeeplyNestedType(_ t: Type, _ stack: Slice<Type>, _ maxDepth: Int) -> Bool {
        if stack.count < maxDepth { return false }
        let identity = identity(of: t)
        if identity == Self.severalIdentities {
            return getRecursionIdentityTarget(t).types.some { isDeeplyNestedType($0, stack, maxDepth) }
        }
        var (count, lastID) = (0, 0)
        for other in stack where hasIdentity(other, identity) {
            // Newer types have higher numbers. Older ones were not made by the nesting.
            if other.id >= lastID {
                count += 1
                if count >= maxDepth { return true }
            }
            lastID = other.id
        }
        return false
    }

    @inline(__always)
    private func identity(of t: Type) -> UInt32 {
        let known = t.knownIdentity
        return known != 0 ? known : findIdentity(of: t)
    }

    @inline(never)
    private func findIdentity(of t: Type) -> UInt32 {
        let target = getRecursionIdentityTarget(t)
        guard target.flags.has(.intersection) else {
            t.knownIdentity = getRecursionIdentityFromTarget(target).raw
            return t.knownIdentity
        }
        var identities = Slice<Int>.empty
        for part in target.types {
            let identity = identity(of: part)
            if identity == Self.severalIdentities { identities.append(contentsOf: part.partIdentities) } else { identities.append(Int(slot: identity)) }
        }
        t.partIdentities = identities
        t.knownIdentity = Self.severalIdentities
        return Self.severalIdentities
    }

    @inline(__always)
    private func hasIdentity(_ t: Type, _ identity: UInt32) -> Bool {
        let own = self.identity(of: t)
        return own == identity || own == Self.severalIdentities && t.partIdentities.contains(Int(slot: identity))
    }

    func getRecursionIdentity(_ t: Type) -> Entity {
        return getRecursionIdentityFromTarget(getRecursionIdentityTarget(t))
    }

    // Get the recursion identity target type from a type. Recursively (a) obtain the target object type of an
    // indexed access (i.e. the T in T[K]), and (b) unwrap nested homomorphic mapped types and return the deepest
    // target type that has a symbol. The unwrapping better preserves unique type identities for mapped types applied
    // to explicitly written object literals. For example in `Mapped<{ x: Mapped<{ x: Mapped<{ x: string }>}>}>`,
    // each of the mapped type applications will have a unique recursion identity (that of their target object type
    // literal) and thus avoid appearing deeply nested.
    func getRecursionIdentityTarget(_ t: Type) -> Type {
        if t.flags.has(.indexedAccess) {
            return getRecursionIdentityTarget(t.objectType)
        }
        if t.objectFlags & .instantiatedMapped == .instantiatedMapped {
            let target = getModifiersTypeFromMappedType(t)
            let hasSymbol = target.exists && (target.symbol.exists || target.flags.has(.intersection) && target.types.some({ t in t.symbol.exists }))
            return hasSymbol ? getRecursionIdentityTarget(target) : t
        }
        return t
    }

    // The recursion identity of a type is an object identity that is shared among multiple instantiations of the type.
    // We track recursion identities in order to identify deeply nested and possibly infinite type instantiations with
    // the same origin. For example, when type parameters are in scope in an object type such as { x: T }, all
    // instantiations of that type have the same recursion identity. The default recursion identity is the object
    // identity of the type, meaning that every type is unique. Generally, types with constituents that could circularly
    // reference the type have a recursion identity that differs from the object identity.
    func getRecursionIdentityFromTarget(_ t: Type) -> Entity {
        // Object and array literals are known not to contain recursive references and don't need a recursion identity.
        if t.flags.has(.object) && !isObjectOrArrayLiteralType(t) {
            if t.objectFlags.has(.reference) && t.node.exists {
                // Deferred type references are tracked through their associated AST node. This gives us finer
                // granularity than using their associated target because each manifest type reference has a
                // unique AST node.
                return Entity(t.node)
            }
            if t.symbol.exists && !(t.objectFlags.has(.anonymous) && t.symbol.flags.has(.class)) && !t.objectFlags.has(.fromTypeNode) {
                // We track object types that have a symbol by that symbol (representing the origin of the type), but
                // exclude the static sides of classes (since they share their symbols with the instance sides) and type
                // references that originate in resolution of AST type nodes (since such type nodes cannot be the source
                // of generative recursion without first being instantiated).
                return Entity(t.symbol)
            }
            if isTupleType(t) && !t.objectFlags.has(.fromTypeNode) {
                return Entity(t.target)
            }
        }
        if t.flags.has(.typeParameter) && t.symbol.exists {
            // We use the symbol of the type parameter such that all "fresh" instantiations of that type parameter
            // have the same recursion identity.
            return Entity(t.symbol)
        }
        if t.flags.has(.conditional) {
            // The root object represents the origin of the conditional type
            return Entity(t.root.node)
        }
        return Entity(t)
    }
}
