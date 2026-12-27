/// Copies a type the way it was written in the source, where it still means the same at its new place.
final class NodeReuse {
    private let b: NodeBuilderImpl
    private let bound: RecoveryBoundary
    private var isNonLocal = true
    private var visitor: NodeVisitor!

    init(_ builder: NodeBuilderImpl, _ bound: RecoveryBoundary) {
        b = builder
        self.bound = bound
        visitor = NodeVisitor(
            b.e,
            visitChild: { [unowned self] node, visitor in
                // Lists keep their positions only in the file the text goes to.
                let wasNonLocal = isNonLocal
                defer { isNonLocal = wasNonLocal }
                isNonLocal = b.ctx.enclosingFile.isNone || b.ctx.enclosingFile != b.e.mostOriginal(node).sourceFile
                return visitor.visitNode(node)
            },
            visitChildren: { [unowned self] nodes, visitor in
                let visited = visitor.visitNodes(nodes)
                if !isNonLocal { return visited }
                return b.f.makeList(Array(visited), flags: visited.flags)
            },
            { [unowned self] in visit($0) })
    }

    func copy(_ node: Node) -> Node { visitor.visitNode(node) }

    // note: also handles renaming type parameters renamed within the current context

    func attachSymbolToLeftmostIdentifier(_ leftmost: Node, _ node: Node, _ sym: Symbol) -> Node {
        func visitorFunc(_ node: Node) -> Node {
            if node == leftmost {
                var type_: Type = .none
                var name: Node = .none
                if sym.exists {
                    type_ = b.ch.getDeclaredTypeOfSymbol(sym)
                    if sym.flags.has(.typeParameter) {
                        name = b.typeParameterToName(type_).node
                    }
                }
                if name.isNone {
                    name = b.newIdentifier(node.text, sym)
                }
                name = b.setTextRange(name, node)
                b.e.addEmitFlags(name, .noAsciiEscaping)
                return name
            }
            return b.setTextRange(NodeVisitor(b.e, visitorFunc).visitEachChild(node), node)
        }
        return visitorFunc(node)
    }

    func trackExistingEntityName(_ node: Node, _ overrideEnclosing: Node) -> (Bool, Node, Symbol) {
        var enclosingDeclaration = b.ctx.enclosingDeclaration
        if overrideEnclosing.exists {
            enclosingDeclaration = overrideEnclosing
        }
        var introducesError = false
        let leftmost = getFirstIdentifier(node)
        if node.isInJavaScriptFile && (isExportsIdentifier(leftmost) || isModuleExportsAccessExpression(leftmost.parent) || (leftmost.parent.kind == .qualifiedName && isModuleIdentifier(leftmost.parent.asQualifiedName.left) && isExportsIdentifier(leftmost.parent.asQualifiedName.right))) {
            introducesError = true
            return (introducesError, b.setTextRange(b.e.deepClone(node), node), .none)
        }
        let meaning = getMeaningOfEntityNameReference(node)
        var sym: Symbol = .none
        if isThisIdentifier(leftmost) {
            // `this` isn't a bindable identifier - skip resolution, find a relevant `this` symbol directly and avoid exhaustive scope traversal
            sym = b.ch.getSymbolOfDeclaration(b.ch.getThisContainer(leftmost, false, false))
            if b.ch.isSymbolAccessible(sym, leftmost, meaning, false).accessibility != .accessible {
                introducesError = true
                b.ctx.tracker.reportInaccessibleThisError()
            }
            return (introducesError, attachSymbolToLeftmostIdentifier(leftmost, node, sym), .none)
        }
        sym = b.ch.resolveEntityName(leftmost, meaning, true, true, .none)
        if b.ctx.enclosingDeclaration.exists && !(sym.exists && sym.flags.has(.typeParameter)) {
            sym = b.ch.getExportSymbolOfValueSymbolIfExported(sym)
            // Some declarations may be transplanted to a new location.
            // When this happens we need to make sure that the name has the same meaning at both locations
            // We also check for the unknownSymbol because when we create a fake scope some parameters may actually not be usable
            // either because they are the expanded rest parameter,
            // or because they are the newly added parameters from the tuple, which might have different meanings in the original context
            let symAtLocation = b.ch.resolveEntityName(leftmost, meaning, true, true, b.ctx.enclosingDeclaration)
            if symAtLocation == b.ch.unknownSymbol || (symAtLocation.isNone && sym.exists) || (symAtLocation.exists && sym.exists && b.ch.getSymbolIfSameReference(b.ch.getExportSymbolOfValueSymbolIfExported(symAtLocation), sym).isNone) {
                // In isolated declaration we will not do rest parameter expansion so there is no need to report on these.
                if symAtLocation != b.ch.unknownSymbol {
                    b.ctx.tracker.reportInferenceFallback(node)
                }
                introducesError = true
                return (introducesError, b.setTextRange(b.e.deepClone(node), node), sym)
            } else {
                sym = symAtLocation
            }
        }
        if sym.exists {
            // If a parameter is resolvable in the current context it is also visible, so no need to go to symbol accesibility
            if sym.flags.has(.functionScopedVariable) && sym.valueDeclaration.exists {
                if isPartOfParameterDeclaration(sym.valueDeclaration) || sym.valueDeclaration.kind == .jsDocParameterTag {
                    return (introducesError, attachSymbolToLeftmostIdentifier(leftmost, node, sym), .none)
                }
            }
            if !sym.flags.has(.typeParameter) && !isDeclarationName(node) && b.ch.isSymbolAccessible(sym, enclosingDeclaration, meaning, false).accessibility != .accessible {
                b.ctx.tracker.reportInferenceFallback(node)
                introducesError = true
            } else {
                b.ctx.tracker.trackSymbol(sym, enclosingDeclaration, meaning)
            }
            return (introducesError, attachSymbolToLeftmostIdentifier(leftmost, node, sym), .none)
        }
        return (introducesError, b.setTextRange(b.e.deepClone(node), node), .none)
    }

    func tryVisitIndexedAccess(_ node: Node) -> Node {
        let resultObjectType = tryVisitSimpleTypeNode(node.asIndexedAccessTypeNode.objectType)
        if resultObjectType.isNone {
            return .none
        }
        return b.setTextRange(b.e.update(node.asIndexedAccessTypeNode) { $0.objectType = resultObjectType; $0.indexType = visitor.visitNode(node.asIndexedAccessTypeNode.indexType) }, node)
    }

    func tryVisitKeyOf(_ node: Node) -> Node {
        let to = node.asTypeOperatorNode
        let t = tryVisitSimpleTypeNode(to.type)
        if t.isNone {
            return .none
        }
        return b.setTextRange(b.e.update(to) { $0.type = t }, node)
    }

    func tryVisitTypeQuery(_ node: Node) -> Node {
        let (introducesError, exprName, _) = trackExistingEntityName(node.asTypeQueryNode.exprName, .none)
        if !introducesError {
            return b.setTextRange(b.e.update(node.asTypeQueryNode) { $0.exprName = exprName; $0.typeArguments = visitor.visitNodes(node.asTypeQueryNode.typeArguments) }, node)
        }
        let serializedName = b.serializeTypeName(node.asTypeQueryNode.exprName, true, visitor.visitNodes(node.asTypeQueryNode.typeArguments))
        if serializedName.exists {
            return b.setTextRange(serializedName, node.asTypeQueryNode.exprName)
        }
        return .none
    }

    func tryVisitTypeReference(_ node: Node) -> Node {
        if isConstTypeReference(node) {
            return .none
        }
        let s = b.tryGetResolvedSymbolFromTypeNode(node)
        if s.isNone {
            return .none  // ???
        }
        if s.flags.has(.typeParameter) {
            let declaredType = b.ch.getDeclaredTypeOfSymbol(s)
            if b.ctx.mapper.exists && b.ch.getMappedType(declaredType, b.ctx.mapper) != declaredType {
                return .none  // refers to type parameter remapped by context (TODO improvement: just return the remapped param name?)
            }
        }
        if !b.canReuseExistingJSTypeNode(node, b.getTypeFromTypeNode(node, false)) {
            // fallback to serialization for jsdoc types that have insufficient or incomplete type args, or are remapped by the checker in only jsdoc contexts
            // TODO: remappings like `promise` -> `Promise<any>` are static, we *could* statically remap the nodes, too. But that only matters for `isolatedDeclarations`
            // in JS, should we enable that.
            return .none
        }
        let (introducesError, newName, _) = trackExistingEntityName(node.asTypeReferenceNode.typeName, .none)
        if !introducesError {
            let typeArguments = visitor.visitNodes(node.asTypeReferenceNode.typeArguments)
            return b.setTextRange(b.e.update(node.asTypeReferenceNode) { $0.typeName = newName; $0.typeArguments = typeArguments }, node)
        } else {
            let serializedName = b.serializeTypeName(node.asTypeReferenceNode.typeName, false, visitor.visitNodes(node.asTypeReferenceNode.typeArguments))
            if serializedName.exists {
                return b.setTextRange(serializedName, node.asTypeReferenceNode.typeName)
            }
            return .none
        }
    }

    func tryVisitSimpleTypeNode(_ node: Node) -> Node {
        let innerNode = node.skippingParentheses
        switch innerNode.kind {
        case .typeReference:
            return tryVisitTypeReference(innerNode)
        case .typeQuery:
            return tryVisitTypeQuery(innerNode)
        case .indexedAccessType:
            return tryVisitIndexedAccess(innerNode)
        case .typeOperator:
            if innerNode.asTypeOperatorNode.operatorKind == .keyOfKeyword {
                return tryVisitKeyOf(innerNode)
            }
        default:
            break
        }
        return visitor.visitNode(node)
    }

    func visitExistingNodeTreeSymbolsWorker(_ node: Node) -> Node {
        var node = node
        // !!! TODO: the reparser *should* make all the jsdoc remapping logic here redundant,
        // assuming we only ever try to preserve reparsed nodes and never walk back to the jsdoc "originals"
        // accidentally.
        // Still, what can be ported of the logic is here, just in case.
        // Begin JSDoc handling
        if node.kind == .jsDocTypeExpression {
            // Unwrap JSDocTypeExpressions
            return visitor.visitNode(node.asJSDocTypeExpression.type)
        }
        // !!! TODO: We don't _actually_ support jsdoc namepath types, emit `any` instead; verify we handle as gracefully as strada
        if node.kind == .jsDocAllType {
            return b.f.makeKeywordTypeNode(.anyKeyword)
        }
        // !!! TODO: verify JSDocUnknwonType is hopefully just parsed into `unknown` upfront; the kind no longer exists
        // if node.Kind == ast.KindJSDocUnknownType {
        // 	return b.f.NewKeywordTypeNode(ast.KindUnknownKeyword)
        // }
        if node.kind == .jsDocNullableType {
            let unionMembers = Slice<Node>.of(visitor.visitNode(node.asJSDocNullableType.type), b.f.makeLiteralTypeNode(literal: b.f.makeKeywordExpression(.nullKeyword)))
            return b.f.makeUnionTypeNode(types: b.f.makeNodeList(unionMembers))
        }
        if node.kind == .jsDocOptionalType {
            let unionMembers = Slice<Node>.of(visitor.visitNode(node.asJSDocOptionalType.type), b.f.makeKeywordTypeNode(.undefinedKeyword))
            return b.f.makeUnionTypeNode(types: b.f.makeNodeList(unionMembers))
        }
        if node.kind == .jsDocNonNullableType {
            // Unwrap
            return visitor.visitNode(node.asJSDocNonNullableType.type)
        }
        if node.kind == .jsDocVariadicType {
            return b.f.makeArrayTypeNode(elementType: visitor.visitNode(node.asJSDocVariadicType.type))
        }
        if node.kind == .jsDocTypeLiteral {
            var members: Slice<Node> = .none
            for t in node.asJSDocTypeLiteral.jsDocPropertyTags {
                if t.kind != .jsDocPropertyTag && t.kind != .jsDocParameterTag {
                    continue
                }
                let n = t.name
                var targetName: Node = .none
                if n.kind == .identifier {
                    targetName = n
                } else {
                    targetName = n.asQualifiedName.right  // !!! TODO: without typesystem backup, doing this cast unguarded seems really suspect, even though it is what strada does
                }
                let name = visitor.visitNode(targetName)
                let shouldBeOptional = t.asJSDocParameterOrPropertyTag.isBracketed || (t.typeExpression.exists && t.typeExpression.kind == .jsDocOptionalType)
                var question: Node = .none
                if shouldBeOptional {
                    question = b.f.makeToken(.questionToken)
                }
                let ty = visitor.visitNode(t.typeExpression)  // !!! TODO: alternate lookup locations for the type? serialize on demand if it doesn't serialze? strada does something funky here.
                members.append(b.f.makePropertySignatureDeclaration(modifiers: .none, name: name, postfixToken: question, type: ty, initializer: .none))
            }
            return b.f.makeTypeLiteralNode(members: b.f.makeNodeList(members))
        }
        // if (ast.IsExpressionWithTypeArguments(node) || ast.IsTypeReferenceNode(node)) && ast.IsJSDocIndexSignature(node) { /// !!! TODO: JSDocIndexSignature handling hasn't been ported - readd if it's readded
        // 	args := node.TypeArguments()
        // 	if len(args) != 2 {
        // 		return b.f.NewKeywordTypeNode(ast.KindAnyKeyword) // shouldn't be flagged as a jsdoc index signature in the first place
        // 	}
        // 	return b.f.NewTypeLiteralNode(b.f.NewNodeList([]*ast.Node{
        // 		b.f.NewIndexSignatureDeclaration(nil, b.f.NewNodeList([]*ast.Node{
        // 			b.f.NewParameterDeclaration(nil, nil, b.f.NewIdentifier("x"), nil, visitor.VisitNode(args[0]), nil),
        // 		}), visitor.VisitNode(args[1])),
        // 	}))
        // }
        // if node.Kind == ast.KindJSDocFunctionType {} // !!! no longer exists
        // End JSDoc handling
        if node.kind == .typeReference && node.asTypeReferenceNode.typeName.kind == .identifier && node.asTypeReferenceNode.typeName.asIdentifier.text.isEmpty {
            let replacement = b.f.makeKeywordTypeNode(.anyKeyword)
            b.e.setOriginal(replacement, node)
            return replacement
        }
        if node.kind == .thisType {
            // TODO: strada never marks `this` type nodes as an error - it calls `canReuseTypeNode` on it, but that function always returns `true` for `this`
            // type nodes, which in turn fails to verify that the `this` context is the same between the source and target locations. The conservative thing is to
            // _never_ copy a `this`. We could improve this, but strada is *definitely* wrong and overbroad here. (note that we're inling uses of `canReuseTypeNode`
            // in corsa because of the unfurled host structure meaning we don't need to defer to a host object for functionality it needs)
            // bound.markError(nil) // conservative approach
            return node
        }
        if node.kind == .typeParameter {
            let (_, newName, _) = trackExistingEntityName(node.name, .none)
            return b.e.update(node.asTypeParameterDeclaration) { $0.modifiers = visitor.visitModifiers(node.modifiers); $0.name = newName; $0.constraint = visitor.visitNode(node.asTypeParameterDeclaration.constraint); $0.expression = visitor.visitNode(node.asTypeParameterDeclaration.expression); $0.defaultType = visitor.visitNode(node.asTypeParameterDeclaration.defaultType) }
        }
        if node.kind == .indexedAccessType {
            let result = tryVisitIndexedAccess(node)
            if result.exists {
                return result
            }
            bound.markError(nil)
            return node
        }
        if node.kind == .typeReference {
            let result = tryVisitTypeReference(node)
            if result.exists {
                return result
            }
            bound.markError(nil)
            return node
        }
        if node.kind == .typeQuery {
            let result = tryVisitTypeQuery(node)
            if result.exists {
                return result
            }
            bound.markError(nil)
            return node
        }
        if node.kind == .typeOperator {
            if node.asTypeOperatorNode.operatorKind == .uniqueKeyword && node.asTypeOperatorNode.type.kind == .symbolKeyword {
                let nonFakeEnclosing = b.getEnclosingDeclarationIgnoringFakeScope()
                let sameScope = findAncestor(node, { a in a == nonFakeEnclosing })
                if sameScope.isNone {
                    bound.markError(nil)
                    return node
                }
            } else if node.asTypeOperatorNode.operatorKind == .keyOfKeyword {
                let result = tryVisitKeyOf(node)
                if result.exists {
                    return result
                }
                bound.markError(nil)
                return node
            }
        }
        if isLiteralImportTypeNode(node) {
            // assert keyword in imported attributes is deprecated, so we don't reuse types that contain it
            // Ex: import("pkg", { assert: {} }
            if node.asImportTypeNode.attributes.exists && node.asImportTypeNode.attributes.asImportAttributes.token == .assertKeyword {
                bound.markError(nil)
                return node
            }
            let t = b.getTypeFromTypeNode(node, true)
            if t.isNone {
                bound.markError(nil)
                return node
            }
            if node.isInJavaScriptFile {
                // !!! TODO: invalidate node reuse if js fallback logic used in type param list/typeof lookup (but isn't this logic gone?)
                // s := b.ch.symbolNodeLinks.Get(node).resolvedSymbol
            }
            let originalSpec = node.asImportTypeNode.argument.asLiteralTypeNode.literal
            var specifier = b.rewriteModuleSpecifier(node, originalSpec)
            if originalSpec == specifier {
                specifier = visitor.visitNode(specifier)  // visit node if not replaced
            }
            var arg = node.asImportTypeNode.argument
            if specifier != originalSpec {
                arg = b.f.makeLiteralTypeNode(literal: specifier)
            }
            return b.e.update(node.asImportTypeNode) { $0.argument = arg; $0.attributes = visitor.visitNode(node.asImportTypeNode.attributes); $0.qualifier = visitor.visitNode(node.asImportTypeNode.qualifier); $0.typeArguments = visitor.visitNodes(node.asImportTypeNode.typeArguments) }
        }
        if node.name.exists && node.name.kind == .computedPropertyName && !b.ch.hasLateBindableName(node) {
            if !hasDynamicName(node) {
                // !!! TODO: This matches strada, but rather than recursing, this should probably fall down to later cases.
                // Take a `["field"]` property declaration - it still needs a `: any` appended to it
                return visitor.visitEachChild(node)
            }
            // !!! TODO: this condition matches strada, but it just seems wrong? Or at the very least extraordinarily approximate, and doesn't flag a builder error...
            let shouldRemoveDeclaration = !(b.ctx.internalFlags.has(.allowUnresolvedNames) && isEntityNameExpression(node.name.asComputedPropertyName.expression) && b.ch.checkComputedPropertyName(node.name).flags.has(.any))
            if shouldRemoveDeclaration {
                return .none
            }
        }
        if (node.isFunctionLike && node.type.isNone) || (node.kind == .propertyDeclaration && node.type.isNone && node.initializer.isNone) || (node.kind == .propertySignature && node.type.isNone && node.initializer.isNone) || (node.kind == .parameter && node.type.isNone && node.initializer.isNone) {
            var visited = visitor.visitEachChild(node)
            if visited == node {
                visited = b.setTextRange(b.e.clone(node), node)
            }
            node = visited
            let newType = b.f.makeKeywordTypeNode(.anyKeyword)
            switch node.kind {
            case .propertyDeclaration:
                return b.e.update(node.asPropertyDeclaration) { $0.type = newType; $0.initializer = .none }
            case .propertySignature:
                return b.e.update(node.asPropertySignatureDeclaration) { $0.type = newType; $0.initializer = .none }
            case .parameter:
                return b.e.update(node.asParameterDeclaration) { $0.modifiers = .none; $0.type = newType; $0.initializer = .none }
            case .methodSignature:
                return b.e.update(node.asMethodSignatureDeclaration) { $0.type = newType }
            case .callSignature:
                return b.e.update(node.asCallSignatureDeclaration) { $0.type = newType }
            case .jsDocSignature:
                return b.e.update(node.asJSDocSignature) { $0.type = newType }
            case .constructSignature:
                return b.e.update(node.asConstructSignatureDeclaration) { $0.type = newType }
            case .indexSignature:
                return b.e.update(node.asIndexSignatureDeclaration) { $0.type = newType }
            case .functionType:
                return b.e.update(node.asFunctionTypeNode) { $0.type = newType }
            case .constructorType:
                return b.e.update(node.asConstructorTypeNode) { $0.type = newType }
            default:
                break
            }
        }
        if node.kind == .computedPropertyName && isEntityNameExpression(node.asComputedPropertyName.expression) {
            let (introducesError, result, _) = trackExistingEntityName(node.asComputedPropertyName.expression, .none)
            if !introducesError {
                return b.e.update(node.asComputedPropertyName) { $0.expression = result }
            } else {
                // !!! TODO: rewriting computed names based on evaluator/typecheck results?
                // strada's behavior seems hard to justify vs marking an error and moving on
                bound.markError(nil)
                return visitor.visitEachChild(node)
            }
        }
        if node.kind == .typePredicate {
            var parameterName: Node = .none
            if node.asTypePredicateNode.parameterName.kind == .identifier {
                let (introducesError, result, _) = trackExistingEntityName(node.asTypePredicateNode.parameterName, .none)
                // Should not usually happen the only case is when a type predicate comes from a JSDoc type annotation with it's own parameter symbol definition.
                // /** @type {(v: unknown) => v is undefined} */
                // const isUndef = v => v === undefined;
                if introducesError {
                    bound.markError(nil)
                }
                parameterName = result
            } else {
                parameterName = b.e.clone(node.asTypePredicateNode.parameterName)
            }
            return b.e.update(node.asTypePredicateNode) { $0.assertsModifier = visitor.visitNode(node.asTypePredicateNode.assertsModifier); $0.parameterName = parameterName; $0.type = visitor.visitNode(node.asTypePredicateNode.type) }
        }
        if node.kind == .conditionalType {
            let checkType = visitor.visitNode(node.asConditionalTypeNode.checkType)
            let dispose = b.enterNewScope(node, .none, b.ch.getInferTypeParameters(node), .none, .none)
            let extendsType = visitor.visitNode(node.asConditionalTypeNode.extendsType)
            let trueType = visitor.visitNode(node.asConditionalTypeNode.trueType)
            dispose()
            let falseType = visitor.visitNode(node.asConditionalTypeNode.falseType)
            return b.e.update(node.asConditionalTypeNode) { $0.checkType = checkType; $0.extendsType = extendsType; $0.trueType = trueType; $0.falseType = falseType }
        }
        // style applications
        if node.kind == .tupleType || (!b.ctx.flags.has(.multilineObjectLiterals) && node.kind == .typeLiteral) || node.kind == .mappedType {
            // make tuples/types/mappedtypes single line
            var res = visitor.visitEachChild(node)
            if res == node {
                res = b.e.clone(res)
                res = b.setTextRange(res, node)
            }
            b.e.addEmitFlags(res, .singleLine)
            return res
        }
        if node.isStringLiteralLike {
            // Preserve the original characters of the literal (e.g. emojis) in declaration emit
            // rather than escaping them as ASCII Unicode escapes. Mirrors TypeScript's behavior
            // for synthesized string literal types in the node builder (checker.ts:6853).
            let c = b.e.clone(node)
            if node.kind == .stringLiteral && b.ctx.flags.has(.useSingleQuotesForStringLiteralType) && !node.asStringLiteral.tokenFlags.has(.singleQuote) {
                // set single quote on string literals
                c.asStringLiteral.tokenFlags |= .singleQuote
            }
            b.e.addEmitFlags(c, .noAsciiEscaping)
            return c
        }
        return visitor.visitEachChild(node)
    }

    /// Puts together the visitor that goes over the tree.
    private func visit(_ node: Node) -> Node {
        // If there was an error in a sibling node bail early, the result will be discarded anyway
        if bound.hadError {
            return node
        }
        let recover_ = bound.startRecoveryScope()
        let introducesNewScope = node.isFunctionLike || node.kind == .mappedType
        var exit: (() -> Void)!
        if introducesNewScope {
            var params: Slice<Symbol> = .none
            var typeParams: Slice<Type> = .none
            if node.isFunctionLike {
                let sig = b.ch.getSignatureFromDeclaration(node)
                params = sig.parameters
                typeParams = sig.typeParameters
            } else if node.kind == .conditionalType {
                typeParams = b.ch.getInferTypeParameters(node)
            } else if node.kind == .mappedType {
                typeParams = .of(b.ch.getDeclaredTypeOfTypeParameter(b.ch.getSymbolOfDeclaration(node.asMappedTypeNode.typeParameter)))
            }
            exit = b.enterNewScope(node, params, typeParams, .none, .none)
        }
        var result = visitExistingNodeTreeSymbolsWorker(node)
        if exit != nil {
            exit()
        }
        if result == node && !nodeIsSynthesized(node) {
            result = b.e.deepClone(node)  // always clone a new node
        }
        // We want to clone the subtree, so when we mark it up with __pos and __end in quickfixes,
        //  we don't get odd behavior because of reused nodes. We also need to clone to _remove_
        //  the position information if the node comes from a different file than the one the node builder
        //  is set to build for (even though we are reusing the node structure, the position information
        //  would make the printer print invalid spans for literals and identifiers, and the formatter would
        //  choke on the mismatched positonal spans between a parent and an injected child from another file).
        result = b.setTextRange(result, node)
        if bound.hadError {
            if isTypeNode(node) && !(node.kind == .typePredicate) {
                bound.endRecoveryScope(recover_)
                // TODO: this fallback matches strada behavior, but it lacks any verification that the type from `node` actually matches
                // the type we'd expect at this traversal position within the parent type.
                let t = b.getTypeFromTypeNode(node, false)
                return b.typeToTypeNode(t)
            }
            return b.setTextRange(b.e.clone(node), node)
        }
        return result
    }
}
