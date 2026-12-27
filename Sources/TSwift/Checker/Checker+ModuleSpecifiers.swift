extension Checker {
    /// The string that names the module a declaration imports from, if it is one.
    func moduleSpecifier(of declaration: Node) -> Node {
        let specifier = writtenModuleSpecifier(of: declaration)
        return specifier.exists && specifier.kind == .stringLiteral ? specifier : .none
    }

    private func writtenModuleSpecifier(of node: Node) -> Node {
        switch node.kind {
        case .variableDeclaration, .bindingElement:
            let call = findAncestor(node.initializer) { isRequireCall($0, true) || isImportCall($0) }
            return call.exists ? call.arguments[0] : .none
        case .importDeclaration, .exportDeclaration, .jsDocImportTag:
            return node.moduleSpecifier
        case .importEqualsDeclaration:
            let reference = node.asImportEqualsDeclaration.moduleReference
            return reference.kind == .externalModuleReference ? reference.expression : .none
        case .importClause, .namespaceExport:
            return node.parent.moduleSpecifier
        case .namespaceImport, .exportSpecifier:
            return node.parent.parent.moduleSpecifier
        case .importSpecifier:
            return node.parent.parent.parent.moduleSpecifier
        case .importType:
            return isLiteralImportTypeNode(node) ? node.asImportTypeNode.argument.asLiteralTypeNode.literal : .none
        default:
            return .none
        }
    }
}
