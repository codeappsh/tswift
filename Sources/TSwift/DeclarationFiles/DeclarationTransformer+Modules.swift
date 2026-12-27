extension DeclarationTransformer {
    func transformModuleDeclaration(_ input: ModuleDeclaration) -> Node {
        // It'd be good to collapse those back in the declaration output, but the AST can't represent the
        // `namespace a.b.c` shape for the printer (without using invalid identifier names).
        let mods = ensureModifiers(input.node)
        let saveNeedsDeclare = needsDeclare
        needsDeclare = false
        let inner = input.body
        var keyword = input.keyword
        if keyword != .globalKeyword && (input.name.isNone || !(input.name.kind == .stringLiteral)) {
            keyword = .namespaceKeyword
        }
        let attributes = visitor.visitNode(input.attributes)
        if inner.exists && inner.kind == .moduleBlock {
            let oldNeedsScopeFix = needsScopeFixMarker
            let oldHasScopeFix = resultHasScopeMarker
            resultHasScopeMarker = false
            needsScopeFixMarker = false
            let statements = visitor.visitNodes(inner.statements)
            var lateStatements = transformAndReplaceLatePaintedStatements(statements)
            if input.flags.has(.ambient) {
                needsScopeFixMarker = false  // If it was `declare`'d everything is implicitly exported already, ignore late printed "privates"
            }
            // With the final list of statements, there are 3 possibilities:
            // 1. There's an export assignment or export declaration in the namespace - do nothing
            // 2. Everything is exported and there are no export assignments or export declarations - strip all export modifiers
            // 3. Some things are exported, some are not, and there's no marker - add an empty marker
            if !isGlobalScopeAugmentation(input.node) && !resultHasScopeMarker && !hasScopeMarker(lateStatements) {
                if needsScopeFixMarker {
                    lateStatements = f.makeNodeList(lateStatements.nodes.appending(createEmptyExports()))
                } else {
                    lateStatements = exportStrippingVisitor.visitNodes(lateStatements)
                }
            }
            let body = context.update(inner.asModuleBlock) { $0.statements = lateStatements }
            needsDeclare = saveNeedsDeclare
            needsScopeFixMarker = oldNeedsScopeFix
            resultHasScopeMarker = oldHasScopeFix
            return context.update(input) { $0.modifiers = mods; $0.keyword = keyword; $0.attributes = attributes; $0.body = body }
        }
        if inner.exists {
            // trigger visit. ignore result (is deferred, so is just inner unless elided)
            _ = visitor.visitNode(inner)
            // eagerly transform nested namespaces (the nesting doesn't need any elision or painting done)
            let original = context.mostOriginal(inner)
            let id = Int(original.raw)
            let body = lateStatementReplacementMap[id]
            lateStatementReplacementMap.remove(id)
            return context.update(input) { $0.modifiers = mods; $0.keyword = keyword; $0.attributes = attributes; $0.body = body }
        }
        return context.update(input) { $0.modifiers = mods; $0.keyword = keyword; $0.attributes = attributes; $0.body = .none }
    }

    func stripExportModifiers(_ statement: Node) -> Node {
        if statement.isNone {
            return .none
        }
        let parseNode = context.parseNode(statement)
        if statement.kind == .importEqualsDeclaration || (parseNode.exists && !resolver.getEffectiveDeclarationFlags(parseNode, .default).isEmpty) || !canHaveModifiers(statement) {
            // `export import` statements should remain as-is, as imports are _not_ implicitly exported in an ambient namespace
            // Likewise, `export default` classes and the like and just be `default`, so we preserve their `export` modifiers, too
            return statement
        }
        let oldFlags = statement.combinedModifierFlags
        if !oldFlags.has(.export) {
            return statement
        }
        let newFlags = oldFlags & (.all ^ .export)
        let modifiers = createModifiersFromModifierFlags(newFlags, { f.makeModifier($0) })
        let list = f.makeModifierList(modifiers)
        let copy = f.clone(statement)
        copy.modifiers = list
        return context.keep(copy, insteadOf: statement)
    }

    func createEmptyExports() -> Node {
        f.makeExportDeclaration(
            modifiers: .none, isTypeOnly: false, exportClause: f.makeNamedExports(elements: f.makeNodeList(.empty)),
            moduleSpecifier: .none, attributes: .none)
    }
}
