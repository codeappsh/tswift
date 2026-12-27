/// Errors for names declared twice in ways that do not merge.
extension Binder {
    mutating func reportDuplicate(_ node: Node, _ symbol: Symbol, _ includes: SymbolFlags, isDefault: Bool) {
        let isDefaultExport = !symbol.declarations.isEmpty
            && (isDefault || node.kind == .exportAssignment && !node.asExportAssignment.isExportEquals)
        let isEnum = (symbol.flags | includes).has(.enum)
        let message: Message = isDefaultExport ? .a_module_cannot_have_multiple_default_exports
            : isEnum ? .enum_declarations_can_only_merge_with_namespace_or_other_enum_declarations
            : symbol.flags.has(.blockScopedVariable) ? .cannot_redeclare_block_scoped_variable_0 : .duplicate_identifier_0
        let needsName = !isDefaultExport && !isEnum

        let place = node.declarationNameOrSelf
        let error = makeError(message, place, needsName ? [displayName(node)] : [])
        if isMisspelledTypeExport(node, symbol) {
            error.related.append(makeError(.did_you_mean_0, node, ["export type { \(node.name.text.string) }"]))
        }
        for (index, declaration) in symbol.declarations.enumerated() {
            let other = declaration.declarationNameOrSelf
            let otherError = makeError(message, other, needsName ? [displayName(declaration)] : [])
            if isDefaultExport {
                otherError.related.append(makeError(index == 0 ? .another_export_default_is_here : .x_and_here, place))
                error.related.append(makeError(.the_first_export_default_is_here, other))
            }
            diagnostics.append(otherError)
        }
        diagnostics.append(error)
    }

    /// `export type T;` was likely meant to be `export type { T }`.
    private func isMisspelledTypeExport(_ node: Node, _ symbol: Symbol) -> Bool {
        node.kind == .typeAliasDeclaration && node.asTypeAliasDeclaration.type.isMissing && node.hasModifier(.export)
            && symbol.flags.has(.alias | .type | .namespace)
    }

    private mutating func displayName(_ node: Node) -> String {
        if node.name.exists { return file.nameText(node.name) }
        let name = declarationName(node)
        return name == SymbolName.missing ? "(Missing)" : name.string
    }
}

extension Node {
    fileprivate var declarationNameOrSelf: Node {
        let name = declarationName
        return name.exists ? name : self
    }
}
