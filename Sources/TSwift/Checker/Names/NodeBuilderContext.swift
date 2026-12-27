/// The state of writing one type, or one other thing, as nodes.
final class NodeBuilderContext {
    let host: Program
    var tracker: SymbolTracker!
    let flagsAtStart: NodeBuilderFlags
    var flags: NodeBuilderFlags
    var internalFlags: NodeBuilderInternalFlags
    var enclosingDeclaration: Node
    let enclosingFile: SourceFileNode

    /// How long the text will be, roughly, to know when to stop.
    var approximateLength = 0
    let maxTruncationLength: Int
    var truncating = false
    var encounteredError = false
    var reportedDiagnostic = false
    var suppressReportInferenceFallback = false

    var depth = 0
    /// -1 to keep named types as names, otherwise how deep to write out what they stand for.
    let maxExpansionDepth: Int
    var canIncreaseExpansionDepth = false
    var expansionTruncated = false

    var typeStack: Slice<Type> = .none
    var visitedTypes: Set<Int> = []
    var symbolDepth: [CompositeSymbolIdentity: Int] = [:]
    var reverseMappedStack: Slice<Symbol> = .none
    var inferTypeParameters: Slice<Type> = .none
    var trackedSymbols: [TrackedSymbol] = []
    var mapper: Mapper = .none
    var enclosingSymbolTypes: [Symbol: Type] = [:]
    var remappedSymbolReferences: [Symbol: Symbol] = [:]
    var scope = Scope()

    /// What names mean within the signature being written.
    struct Scope {
        var typeParameterNames: [Int: Node] = [:]
        var typeParameterNamesByText: Set<Text> = []
        var typeParameterNamesByTextNextNameCount: [Text: Int] = [:]
        var typeParameterSymbolList: Set<Symbol> = []
    }

    init(
        host: Program, enclosingDeclaration: Node, flags: NodeBuilderFlags, internalFlags: NodeBuilderInternalFlags,
        verbosity: VerbosityContext?
    ) {
        self.host = host
        self.enclosingDeclaration = enclosingDeclaration
        enclosingFile = enclosingDeclaration.exists ? enclosingDeclaration.sourceFile : .none
        flagsAtStart = flags
        self.flags = flags
        self.internalFlags = internalFlags
        maxExpansionDepth = verbosity?.level ?? -1
        maxTruncationLength = verbosity?.maxTruncationLength ?? 0
    }
}

/// How much of named types an editor wants to see.
final class VerbosityContext {
    let level: Int
    let maxTruncationLength: Int
    /// Set if a higher level would show more.
    var canIncreaseVerbosity = false
    var truncated = false

    init(level: Int, maxTruncationLength: Int = 0) {
        self.level = level
        self.maxTruncationLength = maxTruncationLength
    }
}

/// What makes two types the same as far as endless nesting goes.
struct CompositeSymbolIdentity: Hashable {
    var isConstructorNode = false
    var symbol = Symbol.none
    var node = Node.none
}

struct CompositeTypeCacheIdentity: Hashable {
    let typeId: Int
    let flags: NodeBuilderFlags
    let internalFlags: NodeBuilderInternalFlags
    var inferTypeParameters: TypeKey = .none
}

struct SerializedTypeEntry {
    let node: Node
    let truncating: Bool
    let addedLength: Int
    let trackedSymbols: [TrackedSymbol]
}

struct ModuleSpecifierResult {
    var specifier: Text
    var importAttributesType: Type = .none
}

extension Dictionary where Value: Handle {
    /// The value, or nothing, and whether there was one.
    func lookup(_ key: Key) -> (Value, Bool) {
        guard let value = self[key] else { return (.none, false) }
        return (value, true)
    }
}
