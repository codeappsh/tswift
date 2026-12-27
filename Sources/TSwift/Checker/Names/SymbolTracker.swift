/// Is told what comes up while types are written as nodes: symbols that are used, and what cannot be written.
protocol SymbolTracker: AnyObject {
    /// True if an error was reported about the symbol.
    @discardableResult
    func trackSymbol(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Bool
    func reportInaccessibleThisError()
    func reportPrivateInBaseOfClassExpression(_ propertyName: Text)
    func reportInaccessibleUniqueSymbolError()
    func reportCyclicStructureError()
    func reportLikelyUnsafeImportRequiredError(_ specifier: Text, _ symbolName: Text)
    func reportTruncationError()
    func reportNonlocalAugmentation(_ containingFile: SourceFileNode, _ parentSymbol: Symbol, _ augmentingSymbol: Symbol)
    func reportNonSerializableProperty(_ propertyName: Text)
    func reportInferenceFallback(_ node: Node)
    func pushErrorFallbackNode(_ node: Node)
    func popErrorFallbackNode()
}

struct TrackedSymbol {
    let symbol: Symbol
    let enclosingDeclaration: Node
    let meaning: SymbolFlags
}

/// Remembers in the context what was reported, and passes it on.
final class SymbolTrackerImpl: SymbolTracker {
    /// The context owns this.
    unowned let context: NodeBuilderContext
    let inner: SymbolTracker!
    var disableTrackSymbol = false

    init(_ context: NodeBuilderContext, _ tracker: SymbolTracker?) {
        self.context = context
        var tracker = tracker
        while let wrapper = tracker as? SymbolTrackerImpl { tracker = wrapper.inner }
        inner = tracker
    }
}

/// An attempt to reuse a node that was written in the source. Errors are kept until it is known whether
/// the attempt worked.
final class RecoveryBoundary {
    let ctx: NodeBuilderContext
    var hadError = false
    var deferredReports: [() -> Void] = []
    var trackedSymbols: [TrackedSymbol] = []
    let oldTracker: SymbolTracker!
    let oldTrackedSymbols: [TrackedSymbol]
    let oldEncounteredError: Bool
    let oldApproximateLength: Int

    init(_ context: NodeBuilderContext) {
        ctx = context
        oldTracker = context.tracker
        oldTrackedSymbols = context.trackedSymbols
        oldEncounteredError = context.encounteredError
        oldApproximateLength = context.approximateLength
    }
}

/// How far a boundary was when a part of it began.
struct RecoveryScope {
    let trackedSymbolsTop: Int
    let unreportedErrorsTop: Int
    let hadError: Bool
}

/// Hands what is reported within a boundary to the boundary.
final class WrappingTracker: SymbolTracker {
    let wrapped: SymbolTracker
    unowned let bound: RecoveryBoundary

    init(_ wrapped: SymbolTracker, _ bound: RecoveryBoundary) {
        self.wrapped = wrapped
        self.bound = bound
    }
}
