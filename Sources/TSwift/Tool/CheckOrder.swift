/// The orders in which Microsoft's test cases ask a checker about their files. None of them should change what is found.
enum CheckOrder: String {
    case usual = "default"
    /// The last file first.
    case reverse
    /// Every file with a program of its own.
    case isolated
    /// After asking for the type and the symbol of every name, as an editor may do.
    case typesFirst = "typesfirst"
    /// After what an editor asks for when somebody moves through the file. There is no such thing yet for some of it.
    case editorFirst = "editorfirst"

    init(_ variant: TestCase.Variant) { self = variant.settings["checkorder"].flatMap { CheckOrder(rawValue: $0.lowercased()) } ?? .usual }

    /// Everything that is wrong with a program except for its syntax. `load` makes another program that is the same,
    /// which has to stay for as long as the problems do.
    func check(_ program: Program, load: () -> Program) -> [Diagnostic] {
        switch self {
        case .usual, .editorFirst: ProgramChecker.check(program, reporting: .everything)
        case .reverse: check(program, program.files.reversed()) { _ in }
        case .typesFirst: check(program, program.files) { checker in
            for file in files(program).reversed() { checker.askAboutAllNames(in: file.source) }
        }
        case .isolated: files(program).flatMap { file in
            let program = load()
            return check(program, program.files.filter { $0.path == file.path }) { _ in }
        }
        }
    }

    private func files(_ program: Program) -> [ProgramFile] { program.files.filter { !FileChecker.isSkipped($0, program.options) } }

    private func check(_ program: Program, _ files: [ProgramFile], after prepare: (Checker) -> Void) -> [Diagnostic] {
        let checker = Checker(program)
        defer { checker.close() }
        return checker.run {
            prepare(checker)
            return files.flatMap { FileChecker(program: program, file: $0, checker: checker).diagnostics } + checker.getGlobalDiagnostics()
        }
    }
}

extension Checker {
    /// The innermost and last names come first.
    fileprivate func askAboutAllNames(in file: SourceFile) {
        file.bindIfNeeded(scanCache)
        var nodes: [Node] = []
        func visit(_ node: Node) -> Bool {
            if !node.flags.has(.reparsed) { nodes.append(node) }
            return node.forEachChild(visit)
        }
        _ = file.node.forEachChild(visit)
        for node in nodes.reversed() where isExpressionNode(node) || node.kind == .identifier || isDeclarationName(node) { ask(about: node) }
    }

    /// Writing the answers down can lead to more questions, so that belongs to it.
    private func ask(about node: Node) {
        if node.kind != .omittedExpression {
            _ = typeToString(getTypeAtLocation(node))
            if isExpression(node) {
                let type = getContextualType(node, .none)
                if type.exists { _ = typeToString(type) }
            }
        }
        let symbol = getSymbolAtLocation(getReparsedNodeForNode(node), true)
        if symbol.exists { _ = symbolToString(symbol) }
        if isCallLikeExpression(node) {
            let signature = getResolvedSignature(node, nil, .normal)
            if signature.exists { _ = signatureToString(signature) }
        }
    }
}
