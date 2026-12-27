/// Whether a namespace leaves anything behind when the program runs.
enum ModuleInstanceState: UInt8, Comparable {
    case unknown, nonInstantiated, instantiated, constEnumOnly

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

extension Node {
    var moduleInstanceState: ModuleInstanceState {
        let body = asModuleDeclaration.body
        // Most namespaces have a function or variable in plain sight.
        if body.isNone || body.kind == .moduleBlock && body.statements.contains(where: \.isPlainlyInstantiated) {
            return .instantiated
        }
        var search = InstanceSearch()
        return search.state(ofModule: self)
    }

    private var isPlainlyInstantiated: Bool {
        switch kind {
        case .variableStatement, .functionDeclaration, .classDeclaration, .expressionStatement: true
        default: false
        }
    }
}

/// Looks through a namespace and everything its exports refer to, each node once.
private struct InstanceSearch {
    private var ancestors: [Node] = []
    private var visited: [Node: ModuleInstanceState] = [:]

    mutating func state(ofModule node: Node) -> ModuleInstanceState {
        let body = node.asModuleDeclaration.body
        return body.isNone ? .instantiated : inside(node) { $0.state(of: body) }
    }

    private mutating func inside<T>(_ node: Node, _ body: (inout Self) -> T) -> T {
        ancestors.append(node)
        defer { ancestors.removeLast() }
        return body(&self)
    }

    private mutating func state(of node: Node) -> ModuleInstanceState {
        if let known = visited[node] { return known == .unknown ? .nonInstantiated : known }
        visited[node] = .unknown
        let state = findState(of: node)
        visited[node] = state
        return state
    }

    private mutating func findState(of node: Node) -> ModuleInstanceState {
        switch node.kind {
        case .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration: return .nonInstantiated
        case .enumDeclaration: return node.isConstEnum ? .constEnumOnly : .instantiated
        case .importDeclaration, .jsImportDeclaration, .importEqualsDeclaration:
            return node.hasModifier(.export) ? .instantiated : .nonInstantiated
        case .exportDeclaration: return state(ofExport: node)
        case .moduleBlock: return state(ofBlock: node)
        case .moduleDeclaration: return state(ofModule: node)
        default: return .instantiated
        }
    }

    private mutating func state(ofBlock node: Node) -> ModuleInstanceState {
        inside(node) { search in
            var result = ModuleInstanceState.nonInstantiated
            for statement in node.statements {
                let state = search.state(of: statement)
                if state == .instantiated { return state }
                if state == .constEnumOnly { result = state }
            }
            return result
        }
    }

    /// `export { a, b }` is what its most substantial name is.
    private mutating func state(ofExport node: Node) -> ModuleInstanceState {
        let export = node.asExportDeclaration
        guard export.moduleSpecifier.isNone, export.exportClause.kind == .namedExports else { return .instantiated }
        return inside(node) { search in
            search.inside(export.exportClause) { search in
                var result = ModuleInstanceState.nonInstantiated
                for specifier in export.exportClause.elements {
                    result = max(result, search.state(ofTarget: specifier))
                    if result == .instantiated { break }
                }
                return result
            }
        }
    }

    private mutating func state(ofTarget specifier: Node) -> ModuleInstanceState {
        let name = specifier.propertyName.exists ? specifier.propertyName : specifier.name
        guard name.kind == .identifier else { return .instantiated }
        let saved = ancestors
        defer { ancestors = saved }
        var node = specifier
        while true {
            node = ancestors.popLast() ?? node.parent
            if node.isNone { return .instantiated }
            guard node.kind == .block || node.kind == .moduleBlock || node.kind == .sourceFile else { continue }
            let found = inside(node) { $0.state(named: name.text, in: node.statements) }
            if found != .unknown { return found }
        }
    }

    private mutating func state(named name: Text, in statements: NodeList) -> ModuleInstanceState {
        var found = ModuleInstanceState.unknown
        for statement in statements where statement.declares(name) {
            found = max(found, state(of: statement))
            // What an import alias stands for is not known here, so it counts as existing.
            if statement.kind == .importEqualsDeclaration { found = .instantiated }
            if found == .instantiated { return found }
        }
        return found
    }
}

extension Node {
    fileprivate func declares(_ name: Text) -> Bool {
        if self.name.exists { return self.name.kind == .identifier && self.name.text == name }
        return kind == .variableStatement
            && asVariableStatement.declarationList.asVariableDeclarationList.declarations.contains { $0.declares(name) }
    }
}
