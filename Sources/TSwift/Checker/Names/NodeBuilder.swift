/// Writes types, signatures and symbols as syntax nodes.
///
/// Each request gets a context, and requests can come up while another is being answered.
final class NodeBuilder {
    private var ctxStack: [NodeBuilderContext?] = []
    let impl: NodeBuilderImpl
    /// For editors only.
    var verbosity: VerbosityContext?

    init(_ checker: Checker, _ emitContext: EmitContext = EmitContext()) { impl = NodeBuilderImpl(checker, emitContext) }

    func enterContext(
        _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags,
        _ tracker: SymbolTracker?
    ) {
        ctxStack.append(impl.ctx)
        let context = NodeBuilderContext(
            host: impl.ch.program, enclosingDeclaration: enclosingDeclaration, flags: flags,
            internalFlags: internalFlags, verbosity: verbosity)
        context.tracker = SymbolTrackerImpl(context, tracker)
        impl.ctx = context
    }

    func exitContext(_ result: Node) -> Node { closeContext() ? result : .none }

    func exitContextSlice(_ result: Slice<Node>) -> Slice<Node> { closeContext() ? result : .none }

    /// False if what was asked for could not be written.
    private func closeContext() -> Bool {
        let context = impl.ctx!
        propagateVerbosityOut(context)
        if context.truncating && context.flags.has(.noTruncation) { context.tracker.reportTruncationError() }
        impl.ctx = ctxStack.removeLast()
        return !context.encounteredError
    }

    /// Several requests share one verbosity, so nothing is ever cleared.
    private func propagateVerbosityOut(_ context: NodeBuilderContext) {
        guard let verbosity else { return }
        if context.canIncreaseExpansionDepth { verbosity.canIncreaseVerbosity = true }
        if context.expansionTruncated { verbosity.truncated = true }
    }
}

/// Does the work of a `NodeBuilder`.
final class NodeBuilderImpl {
    /// The checker owns this.
    unowned let ch: Checker
    let e: EmitContext
    let pc: PseudoChecker
    var ctx: NodeBuilderContext!

    /// By scope, what was written there before.
    var links: [Node: NodeBuilderLinks] = [:]
    var specifierCache: [Symbol: [ModuleSpecifierKey: ModuleSpecifierResult]] = [:]
    var withoutAbstractSignatures: [Type: Type] = [:]
    /// What made-up identifiers stand for.
    var idToSymbol: [Node: Symbol] = [:]

    init(_ checker: Checker, _ emitContext: EmitContext) {
        ch = checker
        e = emitContext
        pc = PseudoChecker(
            strictNullChecks: checker.strictNullChecks, exactOptionalPropertyTypes: checker.exactOptionalPropertyTypes)
    }

    @inline(__always) var f: NodeFactory {
        _read { yield e.factory }
        _modify { yield &e.factory }
    }

    func linksForScope(_ scope: Node) -> NodeBuilderLinks {
        if let existing = links[scope] { return existing }
        let made = NodeBuilderLinks()
        links[scope] = made
        return made
    }
}

final class NodeBuilderLinks {
    /// What types look like when written at this place.
    var serializedTypes: [CompositeTypeCacheIdentity: SerializedTypeEntry] = [:]
    /// Which kind of names this holds, if it is a made-up scope around where a signature is written.
    var fakeScopeForSignatureDeclaration: FakeScope?
}

enum FakeScope { case params, typeParams }

struct ModuleSpecifierKey: Hashable {
    let file: Text
    let mode: ModuleKind
}
