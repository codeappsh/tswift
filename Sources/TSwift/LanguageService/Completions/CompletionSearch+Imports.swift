/// An import that is being typed and names no module yet, so it can be completed as a whole.
struct ImportStatement {
    /// A keyword that can come next.
    var keyword: Kind?
    /// Whether nothing else can come next.
    var isKeywordOnly = false
    var allowsNewNames = false
    /// The statement so far. Nothing if it cannot be completed as a whole.
    var replacement: TextRange?
    var isTypeOnly = false
    /// Whether `type` could still go in front of the name.
    var canBeTypeOnlyName = false
}

/// Names in import and export statements.
extension CompletionSearch {
    // MARK: Whole statements

    func readImportStatement() -> ImportStatement {
        var statement = ImportStatement()
        let token = contextToken
        let parent = token.parent
        var unfinished = Node.none
        if parent.kind == .importEqualsDeclaration {
            if token.kind == .identifier, navigator.lastToken(of: parent) != token {
                (statement.keyword, statement.isKeywordOnly) = (.fromKeyword, true)
            } else {
                if token.kind != .typeKeyword { statement.keyword = .typeKeyword }
                if parent.asImportEqualsDeclaration.moduleReference.isMissingModuleName { unfinished = parent }
            }
        } else if canBeTypeOnly(parent), canImportWhole(from: parent.parent) {
            unfinished = parent
        } else if parent.kind == .namedImports || parent.kind == .namespaceImport {
            let isBeforeName = token.kind == .openBraceToken || token.kind == .importKeyword || token.kind == .commaToken
            if !parent.parent.isTypeOnly, isBeforeName { statement.keyword = .typeKeyword }
            if canImportWhole(from: parent) {
                if token.kind == .closeBraceToken || token.kind == .identifier {
                    (statement.keyword, statement.isKeywordOnly) = (.fromKeyword, true)
                } else {
                    unfinished = parent.parent.parent
                }
            }
        } else if parent.kind == .exportDeclaration && token.kind == .asteriskToken
                    || parent.kind == .namedExports && token.kind == .closeBraceToken {
            (statement.keyword, statement.isKeywordOnly) = (.fromKeyword, true)
        } else if token.kind == .importKeyword {
            // A lone `import` is no statement as far as the parser is concerned.
            if parent.kind == .sourceFile || parent.kind == .importDeclaration { statement.keyword = .typeKeyword }
            if parent.kind == .sourceFile { unfinished = token }
            if parent.kind == .importDeclaration, parent.moduleSpecifier.isMissingModuleName { unfinished = parent }
        }
        guard unfinished.exists else {
            statement.allowsNewNames = statement.keyword == .typeKeyword
            return statement
        }
        statement.allowsNewNames = true
        statement.replacement = singleLineRange(ofImport: unfinished)
        statement.canBeTypeOnlyName = canBeTypeOnly(unfinished)
        if unfinished.kind == .importDeclaration, unfinished.importClause.exists { statement.isTypeOnly = unfinished.importClause.isTypeOnly }
        if unfinished.kind == .importEqualsDeclaration { statement.isTypeOnly = unfinished.isTypeOnly }
        return statement
    }

    private func canBeTypeOnly(_ specifier: Node) -> Bool {
        specifier.kind == .importSpecifier && (specifier.isTypeOnly || contextToken == specifier.name && contextToken.isTypeWord)
    }

    private func canImportWhole(from bindings: Node) -> Bool {
        if !bindings.parent.parent.moduleSpecifier.isMissingModuleName || bindings.parent.name.exists { return false }
        guard bindings.kind == .namedImports else { return true }
        // With more names there is a statement already. Later lines can be among them, so those do not count.
        let elements = bindings.elements.nodes
        let stray = strayName(in: bindings)
        return (stray.exists ? elements.index(of: stray) : elements.count) < 2
    }

    /// The first name that is really the start of the next statement, as in `import { Foo` before `interface Bar {}`.
    private func strayName(in bindings: Node) -> Node {
        guard bindings.exists, bindings.kind == .namedImports else { return .none }
        return bindings.elements.nodes.find { element in
            element.propertyName.isNone && element.name.keyword.isReservedInModules
                && navigator.precedingToken(before: element.name.pos).kind != .commaToken
        }
    }

    /// Where an import is, if it is on one line. Editors cannot replace more than that.
    private func singleLineRange(ofImport node: Node) -> TextRange? {
        let ancestor = findAncestor(node) { $0.kind == .importDeclaration || $0.kind == .importEqualsDeclaration }
        let node = ancestor.exists ? ancestor : node
        let start = navigator.start(of: node)
        if navigator.areOnSameLine(start, node.end) { return TextRange(start, node.end) }
        // The next statement may have ended up as part of the import.
        var split = Node.none
        switch node.kind {
        case .importDeclaration:
            if node.importClause.exists { split = strayName(in: node.importClause.asImportClause.namedBindings) }
            if split.isNone { split = node.moduleSpecifier }
        case .importEqualsDeclaration: split = node.asImportEqualsDeclaration.moduleReference
        default: return nil
        }
        return split.exists && navigator.areOnSameLine(start, split.pos) ? TextRange(start, split.pos) : nil
    }

    func collectImportStatements() -> Outcome {
        guard importStatement != nil else { return .notThisPlace }
        allowsNewNames = true
        takesImports = true
        return .found
    }

    // MARK: Names of a module

    /// Names between the braces of `import { } from "module"` and `export { } from "module"`.
    func collectImportedNames() -> Outcome {
        guard contextToken.exists else { return .notThisPlace }
        var names = Node.none
        if contextToken.kind == .openBraceToken || contextToken.kind == .commaToken {
            names = contextToken.parent
        } else if contextToken.isTypeWord {
            names = contextToken.parent.parent
        }
        guard names.exists, names.isNamedImportsOrExports else { return .notThisPlace }
        if !contextToken.isTypeWord { keywords = .typeKeyword }
        let isImport = names.kind == .namedImports
        let specifier = (isImport ? names.parent.parent : names.parent).moduleSpecifier
        guard specifier.exists else {
            allowsNewNames = true
            return isImport ? .nothingFits : .notThisPlace
        }
        let module = checker.getSymbolAtLocation(getReparsedNodeForNode(specifier), true)
        guard module.exists else {
            allowsNewNames = true
            return .nothingFits
        }
        group = .member
        allowsNewNames = false
        let fresh = unusedExports(of: module, in: names) { self.isEditing($0) }
        add(fresh)
        if fresh.isEmpty { keywords = .none }
        return .found
    }

    /// What a module exports, without what is in the braces already.
    func unusedExports(of module: Symbol, in names: Node, except isIgnored: (Node) -> Bool) -> Slice<Symbol> {
        let used = Set(names.elements.nodes.filter { !isIgnored($0) }.map(\.propertyNameOrName.text))
        return checker.getExportsAndPropertiesOfModule(module).filtered {
            symbolName($0) != SymbolName.default && !used.contains(symbolName($0))
        }
    }

    /// `import data from "./data.json" with { | }`
    func collectImportAttributes() -> Outcome {
        guard contextToken.exists else { return .notThisPlace }
        let attributes: Node = switch contextToken.kind {
        case .openBraceToken, .commaToken: contextToken.parent
        case .colonToken: contextToken.parent.parent
        default: .none
        }
        guard attributes.exists, attributes.kind == .importAttributes else { return .notThisPlace }
        let used = Set(attributes.asImportAttributes.attributes.nodes.map { $0.asImportAttribute.name.text })
        add(checker.getApparentProperties(checker.getTypeAtLocation(attributes)).filtered { !used.contains(symbolName($0)) })
        return .found
    }

    /// `export { | }` without a module takes the names of the file.
    func collectExportedLocals() -> Outcome {
        guard contextToken.exists, contextToken.kind == .openBraceToken || contextToken.kind == .commaToken,
              contextToken.parent.kind == .namedExports else { return .notThisPlace }
        let container = findAncestor(contextToken.parent) { $0.kind == .sourceFile || $0.kind == .moduleDeclaration }
        group = .none
        allowsNewNames = false
        let exports = container.symbol.exists ? container.symbol.exports : .none
        for (name, symbol) in container.locals { add(symbol, exports.lookup(name).1 ? .optionalMember : .normal) }
        return .found
    }
}

extension Node {
    /// Whether an import does not say yet which module it is from.
    fileprivate var isMissingModuleName: Bool {
        if isMissing { return true }
        let name = kind == .externalModuleReference ? expression : self
        return !name.isStringLiteralLike || name.text.isEmpty
    }
}

extension Kind {
    /// Whether a name like this could never be a variable.
    var isReservedInModules: Bool { isKeyword && !isBetween(.firstContextualKeyword, .lastContextualKeyword) }
}
