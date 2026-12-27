/// Finding out whether the file is a module, and what it imports.
extension Parser {
    // MARK: CommonJS

    /// Records the first use of `require`, `exports` or `module.exports` in a JavaScript file.
    @inline(__always)
    mutating func noteCommonJS(_ node: Node) {
        if _slowPath(isJavaScript), commonJSModuleIndicator.isNone { noteCommonJSInJavaScript(node) }
    }

    private mutating func noteCommonJSInJavaScript(_ node: Node) {
        guard node.isCommonJSIndicator else { return }
        // JSDoc only counts if it ends up in the tree. That is checked at the end.
        if node.flags.has(.jsDoc) { jsDocHasCommonJSConstruct = true } else { commonJSModuleIndicator = node }
    }

    func findCommonJSIndicator(in node: Node) -> Node { findNode(in: node) { $0.isCommonJSIndicator } }

    // MARK: Dynamic imports

    @inline(__always)
    mutating func noteDynamicImport(_ call: Node) {
        let callee = call.asCallExpression.expression.kind
        if callee == .importKeyword || callee == .metaProperty || isJavaScript && callee == .identifier { addDynamicImport(call) }
    }

    private mutating func addDynamicImport(_ call: Node) {
        let arguments = call.asCallExpression.arguments
        guard !arguments.isEmpty, arguments[0].isStringLiteralLike, call.isImportCall || call.isRequireCall else { return }
        dynamicImports.append(DynamicImport(node: call, specifier: arguments[0]))
    }

    // MARK: ES modules

    func findModuleIndicator(_ root: Node) -> Node {
        if scriptKind == .json { return .none }
        for statement in root.asSourceFile.statements where statement.isModuleSyntax { return statement }
        if sourceFlags.has(.possiblyContainsImportMeta) {
            let meta = findNode(in: root) { $0.isImportProperty(named: "meta") }
            if meta.exists { return meta }
        }
        if options.isDeclarationFile { return .none }
        if options.jsxMakesModule, containsJSX {
            let element = findNode(in: root) {
                $0.kind == .jsxOpeningElement || $0.kind == .jsxSelfClosingElement || $0.kind == .jsxFragment
            }
            if element.exists { return element }
        }
        return options.isAlwaysModule ? root : .none
    }

    private func findNode(in root: Node, _ matches: (Node) -> Bool) -> Node {
        if matches(root) { return root }
        var found = Node.none
        root.forEachChild { child in
            found = findNode(in: child, matches)
            return found.exists
        }
        return found
    }
}

extension Node {
    fileprivate var isModuleSyntax: Bool {
        switch kind {
        case .importDeclaration, .exportAssignment, .exportDeclaration: true
        case .importEqualsDeclaration where moduleReference.kind == .externalModuleReference: true
        default: modifiers.modifierFlags.has(.export)
        }
    }

    /// The name of the module an import or export names. Nothing for `import a = b.c` and `export { a }`.
    var externalModuleName: Node {
        switch kind {
        case .importDeclaration, .jsImportDeclaration, .exportDeclaration: return moduleSpecifier
        case .importEqualsDeclaration:
            return moduleReference.kind == .externalModuleReference ? moduleReference.expression : .none
        default: return .none
        }
    }
}

extension SourceFile {
    func collectModuleReferences(_ dynamicImports: [DynamicImport]) {
        for statement in statements { collectReferences(statement, inAmbientModule: false) }
        for found in dynamicImports.sorted(by: { $0.node.pos < $1.node.pos }) { imports.append(found.specifier) }
    }

    private func collectReferences(_ node: Node, inAmbientModule: Bool) {
        switch node.kind {
        case .importDeclaration, .jsImportDeclaration, .exportDeclaration, .importEqualsDeclaration:
            let specifier = node.externalModuleName
            guard specifier.kind == .stringLiteral, !specifier.text.isEmpty else { return }
            // Inside `declare module`, other modules can only be named in full.
            if inAmbientModule, ModuleNames.isRelative(specifier.text) { return }
            imports.append(specifier)
            if !isDeclarationFile { noteNodePrefix(specifier.text) }
        case .moduleDeclaration: collectAmbientModule(node, inAmbientModule: inAmbientModule)
        default: break
        }
    }

    private func collectAmbientModule(_ node: Node, inAmbientModule: Bool) {
        let module = node.asModuleDeclaration
        guard module.name.kind == .stringLiteral || module.keyword == .globalKeyword else { return }
        guard inAmbientModule || isDeclarationFile || module.modifiers.modifierFlags.has(.ambient) else { return }
        if isExternalModule || inAmbientModule && !ModuleNames.isRelative(module.name.text) {
            moduleAugmentations.append(module.name)
        } else if !inAmbientModule {
            ambientModuleNames.append(module.name.text.string)
            if module.body.exists { for statement in module.body.statements { collectReferences(statement, inAmbientModule: true) } }
        }
    }

    private func noteNodePrefix(_ name: Text) {
        if usesNodePrefix == true { return }
        if name.hasPrefix("node:") {
            if !ModuleNames.onlyWithNodePrefix.contains(name.string) { usesNodePrefix = true }
        } else if usesNodePrefix == nil, ModuleNames.nodeCore.contains(name.string) {
            usesNodePrefix = false
        }
    }
}

enum ModuleNames {
    /// `./a`, `../a`, `/a` and `C:\a`.
    static func isRelative(_ name: Text) -> Bool {
        let bytes = name.bytes
        func isSlash(_ index: Int) -> Bool { index < bytes.count && (bytes[index] == 0x2F || bytes[index] == 0x5C) }
        guard let first = bytes.first else { return false }
        if first == 0x2E {
            let dots = bytes.count > 1 && bytes[1] == 0x2E ? 2 : 1
            return bytes.count == dots || isSlash(dots)
        }
        return isSlash(0) || Char(first).isASCIILetter && bytes.count > 1 && bytes[1] == 0x3A && (bytes.count == 2 || isSlash(2))
    }

    static let onlyWithNodePrefix: Set<String> = ["node:quic", "node:sea", "node:sqlite", "node:test", "node:test/reporters"]
    static let nodeCore: Set<String> = [
       
    ]
}
