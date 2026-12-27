/// The bodies of functions that other files cannot see into. What they can notice is the type that a function returns.
struct FunctionBodies {
    /// Of functions that say what they return.
    private(set) var annotated: [Range<Int>] = []
    /// Of those and of the ones in `inferred`, in order.
    private(set) var all: [Range<Int>] = []
    /// Functions where the type follows from what is inside.
    private(set) var inferred: [Node] = []

    init(_ source: SourceFile) {
        // In scripts, functions can add to what is outside of them.
        if source.scriptKind.isJavaScript || source.scriptKind == .json || source.isDeclarationFile { return }
        visit(source.node)
    }

    private mutating func visit(_ node: Node) {
        if node.isFunctionLike, node.body.exists {
            let body = node.body.pos..<node.body.end
            if node.type.exists {
                annotated.append(body)
                all.append(body)
                return
            }
            if Self.isSeenByName(node), !Self.declaresTypes(node.body) {
                inferred.append(node)
                all.append(body)
                // Those inside still count for the text without annotated bodies only.
                var inside = FunctionBodies()
                inside.visitChildren(of: node)
                annotated += inside.annotated
                return
            }
        }
        visitChildren(of: node)
    }

    private init() {}

    private mutating func visitChildren(of node: Node) {
        _ = node.forEachChild {
            visit($0)
            return false
        }
    }

    /// Whether others know the function only by its name and type. The type of one that is an argument, for instance,
    /// can depend on what it is given to, and constructors can add properties.
    private static func isSeenByName(_ node: Node) -> Bool {
        switch node.kind {
        case .functionDeclaration: true
        case .methodDeclaration: node.parent.kind == .classDeclaration
        case .arrowFunction, .functionExpression: node.parent.kind == .variableDeclaration && node.parent.type.isNone
        default: false
        }
    }

    /// The name of a type says nothing about what is in it, so types that are declared inside have to stay the same.
    private static func declaresTypes(_ node: Node) -> Bool {
        switch node.kind {
        case .classDeclaration, .classExpression, .interfaceDeclaration, .typeAliasDeclaration, .enumDeclaration: true
        default: node.forEachChild(declaresTypes)
        }
    }

    /// What the functions in `inferred` return. Nothing if how it is written does not tell all of it.
    func returned(_ checker: Checker) -> UInt64? {
        checker.run {
            var hash: UInt64 = 0xa076_1d64_78bd_642f
            for function in inferred {
                let signature = checker.getSignatureFromDeclaration(function)
                let text = checker.signatureToStringEx(signature, .none, .noTruncation | .useFullyQualifiedType).string
                if Self.leavesSomethingOut(text) { return nil }
                hash = TextHash.mix(hash ^ PathKey(text).fastHash, 0xe703_7ed1_a0b4_28db)
            }
            return hash
        }
    }

    /// A type that goes around in circles or is nested too deep is written as `any` from there on. Unique symbols have
    /// no names here.
    private static func leavesSomethingOut(_ text: String) -> Bool {
        text.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") }.contains { $0 == "any" || $0 == "unique" }
    }
}
