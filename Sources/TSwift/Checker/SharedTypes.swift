import Synchronization

/// The types of declarations that one checker has worked out, for the others to use.
///
/// Checkers can't look at each other's types. But most declarations come to a type that is easy to describe by the
/// declarations it consists of, such as `Map<string, User>`. From that, each checker makes its own type, which takes far less
/// time than to go through everything that a long initializer calls. In one project, the last thread to finish spent most of its time
/// on what others already knew.
final class SharedTypes: Sendable {
    /// Some of a type. Numbers stand for the parts before it.
    enum Part: Sendable {
        /// By its place in `Checker.wellKnownTypes`.
        case wellKnown(Int)
        case string(String)
        case number(Double)
        case bigInt(isNegative: Bool, digits: String)
        case fresh(Int)
        case regular(Int)
        /// What a class, interface or member of an enum stands for as a type.
        case declared(Node)
        /// The type of the value that is declared there.
        case value(Node)
        case reference(Node, [Int])
        case alias(Node, [Int])
        case tuple([(flags: ElementFlags, label: Node)], isReadonly: Bool, [Int])
        case union([Int])
        case intersection([Int])
    }

    private final class Shard: Sendable {
        let descriptions = Mutex<[UInt64: [Part]]>([:])
    }

    /// So that threads hardly ever wait for each other.
    private let shards = (0..<64).map { _ in Shard() }

    private func shard(_ key: UInt64) -> Shard { shards[Int(truncatingIfNeeded: (key &* 0x9E37_79B9_7F4A_7C15) >> 58)] }

    /// All parts of a type, itself last. Empty if it can't be described, nothing if nobody has worked it out yet.
    func description(for key: UInt64) -> [Part]? { shard(key).descriptions.withLock { $0[key] } }

    func keep(_ description: [Part], for key: UInt64) { shard(key).descriptions.withLock { $0[key] = description } }
}

/// What goes on in a checker that can make a type differ from what others get for the same declaration.
struct SharingState {
    /// The calls whose signatures are being worked out, the innermost last.
    var calls: [Node] = []
    /// The outermost of them that was asked for again meanwhile, by its place.
    var outermostCall = Int.max
    /// The same for loops, whose types are not complete yet.
    var outermostLoop = Int.max
    /// How often a type was looked up that only holds for now.
    var passingTypeCount = 0
    /// Whether it reported something in a file while it checked another. Others that don't go the same way would miss that.
    var reportedElsewhere = false
}

extension Checker {
    /// The type of a variable, or what a function returns, from another checker if possible.
    @inline(never)
    func shared(_ declaration: Node, isReturned: Bool = false, _ find: () -> Type) -> Type {
        guard let sharedTypes, canShare(declaration, isReturned: isReturned) else { return find() }
        let key = UInt64(declaration.raw) << 1 | (isReturned ? 1 : 0)
        let known = sharedTypes.description(for: key)
        // If this asks for itself, that is an error.
        let isOpen = !isReturned && typeResolutions.contains { $0.target == Entity(declaration.symbol) && $0.propertyName == .type }
        if let known, !known.isEmpty, !isOpen, let type = make(known) { return type }

        let (outermostCall, outermostLoop, passingTypes, calls) =
            (sharing.outermostCall, sharing.outermostLoop, sharing.passingTypeCount, sharing.calls.count)
        sharing.outermostCall = .max
        sharing.outermostLoop = .max
        let (circularities, problems, loops) = (circularityCount, diagnostics.addedCount, flowLoopStack.count)
        let type = find()
        let isSame = sharing.outermostCall >= calls && sharing.outermostLoop >= loops
            && sharing.passingTypeCount == passingTypes && !sharing.reportedElsewhere
            && circularities == circularityCount && problems == diagnostics.addedCount && inlineLevel == 0
        sharing.outermostCall = min(sharing.outermostCall, outermostCall)
        sharing.outermostLoop = min(sharing.outermostLoop, outermostLoop)
        if known == nil, isSame {
            var description = TypeDescription(root: declaration, wellKnown: wellKnownTypes)
            sharedTypes.keep(describe(type, &description) == nil ? [] : description.parts, for: key)
        }
        return type
    }

    // These are functions of their own because the recorded profile only counts for functions whose branches stay the same, and
    // those that call them are busy.

    @inline(never)
    func findTypeOfVariableOrParameterOrProperty(_ symbol: Symbol) -> Type {
        let declaration = symbol.valueDeclaration
        if sharedTypes == nil || declaration.kind != .variableDeclaration { return getTypeOfVariableOrParameterOrPropertyWorker(symbol) }
        return shared(declaration) { getTypeOfVariableOrParameterOrPropertyWorker(symbol) }
    }

    /// - Parameter known: What is known of its signature so far.
    @inline(never)
    func startCall(_ call: Node, _ known: Signature) {
        if sharedTypes == nil { return }
        if known == resolvingSignature { noteOpenCall(call) }
        sharing.calls.append(call)
    }

    @inline(never)
    func finishCall() {
        if sharedTypes != nil { sharing.calls.removeLast() }
    }

    /// Says that a loop was asked for while the types in it are still being worked out.
    @inline(never)
    func noteOpenLoop(_ key: FlowLoopKey) {
        let place = flowLoopStack.firstIndex { $0.key == key && !$0.types.isEmpty } ?? 0
        sharing.outermostLoop = min(sharing.outermostLoop, place)
    }

    /// Says that a call was asked for while its signature is still being worked out.
    @inline(never)
    func noteOpenCall(_ call: Node) {
        if sharedTypes == nil { return }
        sharing.outermostCall = min(sharing.outermostCall, sharing.calls.lastIndex(of: call) ?? 0)
    }

    /// Only for what is at the top level of a module, as nothing else decides its type. Files that go once they are checked
    /// have nothing that others ask for.
    private func canShare(_ declaration: Node, isReturned: Bool) -> Bool {
        if declaration.type.exists || declaration.isInJavaScriptFile { return false }
        if isReturned {
            let owner = declaration.parent
            guard declaration.typeParameters.isEmpty, owner.exists else { return false }
            switch declaration.kind {
            case .functionDeclaration: if !isTopLevel(declaration) { return false }
            case .arrowFunction, .functionExpression: if owner.kind != .variableDeclaration || !isTopLevelVariable(owner) { return false }
            case .methodDeclaration, .getAccessor:
                guard owner.kind == .classDeclaration, owner.typeParameters.isEmpty, owner.asClassDeclaration.heritageClauses.isNone,
                      isTopLevel(owner) else { return false }
            default: return false
            }
            if isContextSensitive(declaration) { return false }
        } else if !isTopLevelVariable(declaration) {
            return false
        }
        return !isInLeaf(declaration)
    }

    private func isTopLevelVariable(_ declaration: Node) -> Bool {
        declaration.kind == .variableDeclaration && declaration.type.isNone && declaration.initializer.exists
            && declaration.parent.kind == .variableDeclarationList && declaration.parent.parent.kind == .variableStatement
            && isTopLevel(declaration.parent.parent)
    }

    private func isTopLevel(_ statement: Node) -> Bool { statement.parent.kind == .sourceFile || statement.parent.kind == .moduleBlock }

    private func isInLeaf(_ node: Node) -> Bool { program[node.sourceFile].source.isLeaf }

    private var wellKnownTypes: [Type] {
        [anyType, unknownType, undefinedType, undefinedWideningType, missingType, optionalType, nullType, nullWideningType, stringType,
         numberType, bigintType, regularFalseType, falseType, regularTrueType, trueType, booleanType, esSymbolType, voidType, neverType,
         nonPrimitiveType]
    }

    // MARK: Describing

    private struct TypeDescription {
        /// The declaration whose type this is, which must not be described by itself.
        let root: Node
        let wellKnown: [Type]
        var parts: [SharedTypes.Part] = []
        var places: [Type: Int] = [:]
        var open: Set<Type> = []
        static let mostParts = 4096
    }

    /// - Returns: The place of the type in the description, nothing if others can't make it from that.
    private func describe(_ type: Type, _ description: inout TypeDescription) -> Int? {
        if let place = description.places[type] { return place }
        guard description.parts.count < TypeDescription.mostParts, description.open.insert(type).inserted else { return nil }
        defer { description.open.remove(type) }
        guard let part = part(type, &description) else { return nil }
        description.parts.append(part)
        description.places[type] = description.parts.count - 1
        return description.parts.count - 1
    }

    private func describeAll(_ types: Slice<Type>, _ description: inout TypeDescription) -> [Int]? {
        var places: [Int] = []
        for type in types {
            guard let place = describe(type, &description) else { return nil }
            places.append(place)
        }
        return places
    }

    private func part(_ type: Type, _ description: inout TypeDescription) -> SharedTypes.Part? {
        if let place = description.wellKnown.firstIndex(of: type) { return .wellKnown(place) }
        let flags = type.flags
        if !flags.has(.enumLiteral) || flags.has(.union), type.alias.exists {
            let symbol = type.alias.symbol
            guard let declaration = declaration(of: symbol) else { return nil }
            let arguments = type.alias.typeArguments
            let same = arguments.isEmpty ? getDeclaredTypeOfSymbol(symbol) : getTypeAliasInstantiation(symbol, arguments, .none)
            guard same == type, let places = describeAll(arguments, &description) else { return nil }
            return .alias(declaration, places)
        }
        if flags.has(.enumLiteral) {
            guard !flags.has(.union), let declaration = declaration(of: type.symbol) else { return nil }
            let declared = getDeclaredTypeOfSymbol(type.symbol)
            if declared == type { return .declared(declaration) }
            guard declared.flags.has(.freshable), declared.regularType == type else { return nil }
            return describe(declared, &description).map { .regular($0) }
        }
        if flags.has(.stringLiteral | .numberLiteral | .bigIntLiteral) {
            if type.regularType != type { return describe(type.regularType, &description).map { .fresh($0) } }
            switch type.value {
            case .string(let text): return .string(text.string)
            case .number(let number): return .number(number)
            case .bigInt(let value): return .bigInt(isNegative: value.isNegative, digits: value.digits.string)
            default: return nil
            }
        }
        if flags.has(.union) { return type.origin.exists ? nil : describeAll(type.types, &description).map { .union($0) } }
        if flags.has(.intersection) { return describeAll(type.types, &description).map { .intersection($0) } }
        return flags.has(.object) ? objectPart(type, &description) : nil
    }

    private func objectPart(_ type: Type, _ description: inout TypeDescription) -> SharedTypes.Part? {
        let flags = type.objectFlags
        if flags.has(.classOrInterface) {
            // Within itself, a generic one stands for its own instance.
            guard type.typeParameters.isEmpty else { return nil }
            return declaration(ofClass: type).map { .declared($0) }
        }
        if flags.has(.reference) {
            // Those with a node have not decided on their arguments yet.
            guard type.node.isNone else { return nil }
            let target = type.target
            if target.objectFlags.has(.tuple) {
                var elements: [(flags: ElementFlags, label: Node)] = []
                for element in target.elementInfos {
                    if element.labeledDeclaration.exists, isInLeaf(element.labeledDeclaration) { return nil }
                    elements.append((element.flags, element.labeledDeclaration))
                }
                return describeAll(getTypeArguments(type), &description).map { .tuple(elements, isReadonly: target.isReadonlyTuple, $0) }
            }
            guard let declaration = declaration(ofClass: target) else { return nil }
            return describeAll(getTypeArguments(type), &description).map { .reference(declaration, $0) }
        }
        guard flags.has(.anonymous), type.symbol.exists, !type.symbol.flags.has(.transient) else { return nil }
        let node = type.symbol.valueDeclaration
        guard node.exists, node != description.root, !isInLeaf(node) else { return nil }
        switch node.kind {
        case .classDeclaration, .enumDeclaration, .moduleDeclaration, .functionDeclaration, .variableDeclaration: break
        default: return nil
        }
        return getSymbolOfDeclaration(node) == type.symbol && getTypeOfSymbol(type.symbol) == type ? .value(node) : nil
    }

    /// The first declaration of a symbol, if that leads back to it.
    private func declaration(of symbol: Symbol) -> Node? {
        guard symbol.exists, let node = symbol.declarationList.first(where: { _ in true }), !isInLeaf(node) else { return nil }
        return getSymbolOfDeclaration(node) == symbol ? node : nil
    }

    private func declaration(ofClass type: Type) -> Node? {
        guard type.objectFlags.has(.classOrInterface), !type.objectFlags.has(.tuple), let node = declaration(of: type.symbol) else { return nil }
        return getDeclaredTypeOfSymbol(type.symbol) == type ? node : nil
    }

    // MARK: Making

    private func make(_ description: [SharedTypes.Part]) -> Type? {
        let known = wellKnownTypes
        var made: [Type] = []
        func types(_ places: [Int]) -> Slice<Type> { Slice(places.map { made[$0] }) }
        for part in description {
            let type: Type
            switch part {
            case .wellKnown(let place): type = known[place]
            case .string(let value): type = getStringLiteralType(Text(value))
            case .number(let value): type = getNumberLiteralType(value)
            case .bigInt(let isNegative, let digits): type = getBigIntLiteralType(BigIntText(isNegative: isNegative, digits: Text(digits)))
            case .fresh(let place): type = getFreshTypeOfLiteralType(made[place])
            case .regular(let place): type = made[place].regularType
            case .declared(let node): type = getDeclaredTypeOfSymbol(getSymbolOfDeclaration(node))
            case .value(let node): type = getTypeOfSymbol(getSymbolOfDeclaration(node))
            case .reference(let node, let arguments):
                let target = getDeclaredTypeOfSymbol(getSymbolOfDeclaration(node))
                guard target.objectFlags.has(.classOrInterface) else { return nil }
                type = createTypeReference(target, types(arguments))
            case .alias(let node, let arguments):
                let symbol = getSymbolOfDeclaration(node)
                type = arguments.isEmpty ? getDeclaredTypeOfSymbol(symbol) : getTypeAliasInstantiation(symbol, types(arguments), .none)
            case .tuple(let elements, let isReadonly, let arguments):
                let target = getTupleTargetType(
                    Slice(elements.map { TupleElement.make(flags: $0.flags, labeledDeclaration: $0.label) }), isReadonly)
                guard target.objectFlags.has(.tuple) else { return nil }
                type = createTypeReference(target, types(arguments))
            case .union(let members): type = getUnionType(types(members))
            case .intersection(let members): type = getIntersectionType(types(members))
            }
            if type.isNone { return nil }
            made.append(type)
        }
        return made.last
    }
}
