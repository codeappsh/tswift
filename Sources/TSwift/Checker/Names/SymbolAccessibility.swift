enum SymbolAccessibility { case accessible, notAccessible, cannotBeNamed, notResolved }

/// Whether a symbol can be named somewhere, and if not, what to say about it.
struct SymbolAccessibilityResult {
    var exists = true
    var accessibility = SymbolAccessibility.accessible
    /// Aliases that have to be exported for the name to work in a declaration file.
    var aliasesToMakeVisible: Slice<Node> = .none
    var errorSymbolName: Text = .none
    var errorNode: Node = .none
    var errorModuleName: Text = .none

    static var none: Self { Self(exists: false) }
    var isNone: Bool { !exists }

    static func make(
        accessibility: SymbolAccessibility, aliasesToMakeVisible: Slice<Node> = .none, errorSymbolName: Text = .none,
        errorNode: Node = .none, errorModuleName: Text = .none
    ) -> Self {
        Self(
            accessibility: accessibility, aliasesToMakeVisible: aliasesToMakeVisible, errorSymbolName: errorSymbolName,
            errorNode: errorNode, errorModuleName: errorModuleName)
    }
}

/// Which modules export a symbol, for the whole program.
final class ExternalModuleContainerIndex {
    /// False while it is being filled, when it can be asked for already.
    var complete = false
    var containersByTarget: [Symbol: Slice<Symbol>] = [:]
    var moduleOrder: [Symbol: Int] = [:]
    /// Files that were not bound yet, and only export what they declare. Binding them would add nothing to the index.
    var plainFiles: [SourceFileNode: Int] = [:]

    func add(_ target: Symbol, _ container: Symbol) {
        // Modules come one at a time, so if this one is there already it is the last.
        if let last = containersByTarget[target]?.last, last == container { return }
        containersByTarget[target, default: .none].append(container)
    }

    /// The place of a module in the program. Nothing for what is not the symbol of a module.
    func order(of module: Symbol) -> Int? {
        if let known = moduleOrder[module] { return known }
        guard module.exists, let declaration = module.declarationList.first, declaration.kind == .sourceFile else { return nil }
        return plainFiles[declaration.asSourceFile]
    }

    /// Whether all exports of a file are its own declarations, as far as its syntax tells.
    static func isPlain(_ file: SourceFileNode) -> Bool {
        !file.file.isBound && file.isDeclarationFile && file.statements.nodes.allSatisfy {
            $0.kind != .exportDeclaration && $0.kind != .exportAssignment && $0.kind != .importEqualsDeclaration
        }
    }
}

/// Whether a declaration can be seen from outside its file.
struct DeclarationVisibility: LinkRecord {
    static var slotCount: Int { 1 }
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var isVisible: Tristate {
        get { Tristate(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
}

/// Names a symbol table: its kind in the top bits, and what it belongs to below.
enum SymbolTableID {
    static let locals = 0 << 60
    static let exports = 1 << 60
    static let members = 2 << 60
    static let globals = 3 << 60
    static let resolvedExports = 4 << 60
    static let mask = 7 << 60
}
