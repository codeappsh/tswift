extension DeclarationTransformer {
    // Transforms the direct child of a source file into zero or more replacement statements
    func transformTopLevelDeclaration(_ input: Node) -> Node {
        if !state.lateMarkedStatements.isEmpty {
            // Remove duplicates of the current statement from the deferred work queue (this was done via orderedRemoveItem in strada - why? to ensure the same backing array? microop?)
            state.lateMarkedStatements = state.lateMarkedStatements.filtered({ node in node != input })
        }
        if shouldStripInternal(input) {
            return .none
        }
        if input.kind == .importEqualsDeclaration {
            return transformImportEqualsDeclaration(input.asImportEqualsDeclaration)
        }
        if input.kind == .importDeclaration || input.kind == .jsImportDeclaration {
            let res = transformImportDeclaration(input.asImportDeclaration)
            if res.exists && res.kind != .importDeclaration {
                let decl = res.asImportDeclaration
                let replacement = f.makeImportDeclaration(.importDeclaration, modifiers: decl.modifiers, importClause: decl.importClause, moduleSpecifier: decl.moduleSpecifier, attributes: decl.attributes)
                replacement.flags = res.flags
                replacement.loc = res.loc
                context.setOriginal(replacement, res)
                return replacement
            }
            return res
        }
        if isDeclaration(input) && isDeclarationAndNotVisible(context, resolver, input) {
            return .none
        }
        // if (isJSDocImportTag(input)) return;
        // Elide implementation signatures from overload sets
        if input.isFunctionLike && resolver.isImplementationOfOverload(input) {
            return .none
        }
        let original = context.mostOriginal(input)
        let id = Int(original.raw)
        let (_, isExpandoHost) = expandoHosts.lookup(id)
        let (_, hasDeferredExpandoAssignments) = deferredExpandoAssignments.lookup(id)
        if isExpandoHost || hasDeferredExpandoAssignments {
            return createFullExpandoBlock(id)
        }
        let previousEnclosingDeclaration = enclosingDeclaration
        if isEnclosingDeclaration(input) {
            enclosingDeclaration = input
        }
        let canProduceDiagnostic = canProduceDiagnostics(input)
        let oldDiag = state.diagnosticContext
        let oldName = state.errorNameNode
        if canProduceDiagnostic {
            state.diagnosticContext = .declaration(input)
        }
        let saveNeedsDeclare = needsDeclare
        var result: Node = .none
        switch input.kind {
        case .typeAliasDeclaration, .jsTypeAliasDeclaration:
            result = transformTypeAliasDeclaration(input.asTypeAliasDeclaration)
        case .interfaceDeclaration:
            result = transformInterfaceDeclaration(input.asInterfaceDeclaration)
        case .functionDeclaration:
            result = transformFunctionDeclaration(input.asFunctionDeclaration)
        case .moduleDeclaration:
            result = transformModuleDeclaration(input.asModuleDeclaration)
        case .classDeclaration:
            result = transformClassDeclaration(input.asClassDeclaration)
        case .variableStatement:
            result = transformVariableStatement(input.asVariableStatement)
        case .enumDeclaration:
            result = transformEnumDeclaration(input.asEnumDeclaration)
        default:
            // Anything left unhandled is an error, so this should be unreachable
            fatalError("Unhandled top-level node in a declaration file: \(input.kind)")
        }
        enclosingDeclaration = previousEnclosingDeclaration
        state.diagnosticContext = oldDiag
        needsDeclare = saveNeedsDeclare
        state.errorNameNode = oldName
        return result
    }

    func transformTypeAliasDeclaration(_ input: TypeAliasDeclaration) -> Node {
        needsDeclare = false
        var t = visitor.visitNode(input.type)
        if t.isNone {
            // stripInternal can elide an @internal type RHS; fall back like index signatures
            t = f.makeKeywordTypeNode(.anyKeyword)
        }
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = visitor.visitNodes(input.typeParameters); $0.type = t }
    }

    func transformInterfaceDeclaration(_ input: InterfaceDeclaration) -> Node {
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = visitor.visitNodes(input.typeParameters); $0.heritageClauses = visitor.visitNodes(input.heritageClauses); $0.members = visitor.visitNodes(input.members) }
    }

    func transformFunctionDeclaration(_ input: FunctionDeclaration) -> Node {
        if resolver.isExpandoFunctionDeclaration(input.node) {
            tracker.reportExpandoFunctionErrors(input.node)
        }
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.asteriskToken = .none; $0.typeParameters = ensureTypeParams(input.node, input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = ensureType(input.node, false); $0.fullSignature = .none; $0.body = .none }
    }

    func transformEnumDeclaration(_ input: EnumDeclaration) -> Node {
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.members = f.makeNodeList(input.members.nodes.mappedNonNil({ (m: Node) -> Node in
            if shouldStripInternal(m) {
                return .none
            }
            // Rewrite enum values to their constants, if available
            let enumValue = resolver.getEnumMemberValue(m)
            if state.isolatedDeclarations && m.initializer.exists && enumValue.hasExternalReferences && !(m.name.kind == .computedPropertyName) {
                state.report(m, .enum_member_initializers_must_be_computable_without_references_to_external_symbols_with_isolatedDeclarations)
            }
            var newInitializer: Node = .none
            switch enumValue.value {
            case .number(let value):
                if value.isInfinite {
                    if value > 0 {
                        newInitializer = f.makeIdentifier(text: Text("Infinity"))
                    } else {
                        newInitializer = f.makePrefixUnaryExpression(operatorKind: .minusToken, operand: f.makeIdentifier(text: Text("Infinity")))
                    }
                } else if value.isNaN {
                    newInitializer = f.makeIdentifier(text: Text("NaN"))
                } else if value >= 0 {
                    newInitializer = f.makeNumericLiteral(text: Text(number: value), tokenFlags: .none)
                } else {
                    newInitializer = f.makePrefixUnaryExpression(operatorKind: .minusToken, operand: f.makeNumericLiteral(text: Text(number: (-value)), tokenFlags: .none))
                }
            case .string(let value):
                newInitializer = f.makeStringLiteral(text: value, tokenFlags: .none)
            default:
                // nil
                newInitializer = .none
            }
            let result = context.update(m.asEnumMember) { $0.initializer = newInitializer }
            preserveJsDoc(result, m)
            return result
        })) }
    }
}
