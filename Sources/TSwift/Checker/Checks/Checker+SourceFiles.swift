extension Checker {
    func checkSourceFile(_ sourceFile: SourceFileNode, _ checkUnused: Bool) {
        let links = sourceFileLinks.get(sourceFile)
        if !links.typeChecked {
            checkedFile = sourceFile
            // Grammar checking
            checkGrammarSourceFile(sourceFile)
            renamedBindingElementsInTypes = .none
            if fileCheckedInParts != sourceFile {
                checkSourceElements(sourceFile.statements.nodes)
            }
            checkDeferredNodes(sourceFile)
            if isExternalOrCommonJSModule(sourceFile) {
                checkExternalModuleExports(sourceFile.node)
                registerForUnusedIdentifiersCheck(sourceFile.node)
            }
            if !sourceFile.isDeclarationFile && !isCanceled() {
                checkUnusedRenamedBindingElements()
            }
            produceDeferredDiagnostics()
            reportedUnreachableNodes.removeAll()
            forgetFlow()
            links.typeChecked = true
        }
        if checkUnused && !links.unusedChecked {
            // The unused identifiers check relies on a full type check having first been performed
            if !sourceFile.isDeclarationFile && !isCanceled() {
                checkUnusedIdentifiers(links.identifierCheckNodes.elements)
            }
            links.unusedChecked = true
        }
        if isCanceled() {
            wasCanceled = true
        }
    }

    /// Empties what is only kept so that the same is not worked out twice within one file. Other files hardly ever ask.
    private func forgetFlow() {
        precondition(typeCount <= Type.highestNumber, "TSwift ran out of numbers for types")
        flowLoopCache.removeAll()
        flowNodeReachable.removeAll()
        flowNodePostSuper.removeAll()
        discriminatedContextualTypes.removeAll()
    }

    func checkSourceElements(_ nodes: Slice<Node>) {
        for node in nodes {
            if isCanceled() {
                break
            }
            checkSourceElement(node)
        }
    }

    @discardableResult
    func checkSourceElement(_ node: Node) -> Bool {
        if node.exists {
            let saveCurrentNode = currentNode
            let saveWithinUnreachableCode = withinUnreachableCode
            currentNode = node
            instantiationCount = 0
            checkSourceElementWorker(node)
            currentNode = saveCurrentNode
            withinUnreachableCode = saveWithinUnreachableCode
        }
        return false
    }

    func checkSourceElementWorker(_ node: Node) {
        for jsdoc in node.jsDocComments {
            checkJSDocComments(jsdoc)
            if case let tags = jsdoc.asJSDoc.tags, tags.exists {
                for tag in tags.nodes {
                    checkJSDocComments(tag)
                }
            }
        }
        if !withinUnreachableCode && compilerOptions.allowUnreachableCode != .true {
            if checkSourceElementUnreachable(node) {
                withinUnreachableCode = true
            }
        }
        switch node.kind {
        case .typeParameter:
            checkTypeParameter(node)
        case .parameter:
            checkParameter(node)
        case .propertyDeclaration:
            checkPropertyDeclaration(node)
        case .propertySignature:
            checkPropertySignature(node)
        case .constructorType, .functionType, .callSignature, .constructSignature, .indexSignature:
            checkSignatureDeclaration(node)
        case .methodDeclaration, .methodSignature:
            checkMethodDeclaration(node)
        case .classStaticBlockDeclaration:
            checkClassStaticBlockDeclaration(node)
        case .constructor:
            checkConstructorDeclaration(node)
        case .getAccessor, .setAccessor:
            checkAccessorDeclaration(node)
        case .typeReference:
            checkTypeReferenceNode(node)
        case .typePredicate:
            checkTypePredicate(node)
        case .typeQuery:
            checkTypeQuery(node)
        case .typeLiteral:
            checkTypeLiteral(node)
        case .arrayType:
            checkArrayType(node)
        case .tupleType:
            checkTupleType(node)
        case .unionType, .intersectionType:
            checkUnionOrIntersectionType(node)
        case .parenthesizedType, .optionalType, .restType:
            node.forEachChild(checkSourceElement)
        case .thisType:
            checkThisType(node)
        case .typeOperator:
            checkTypeOperator(node)
        case .conditionalType:
            checkConditionalType(node)
        case .inferType:
            checkInferType(node)
        case .templateLiteralType:
            checkTemplateLiteralType(node)
        case .importType:
            checkImportType(node)
        case .namedTupleMember:
            checkNamedTupleMember(node)
        case .indexedAccessType:
            checkIndexedAccessType(node)
        case .mappedType:
            checkMappedType(node)
        case .functionDeclaration:
            checkFunctionDeclaration(node)
        case .block, .moduleBlock:
            checkBlock(node)
        case .variableStatement:
            checkVariableStatement(node)
        case .expressionStatement:
            checkExpressionStatement(node)
        case .ifStatement:
            checkIfStatement(node)
        case .doStatement:
            checkDoStatement(node)
        case .whileStatement:
            checkWhileStatement(node)
        case .forStatement:
            checkForStatement(node)
        case .forInStatement:
            checkForInStatement(node)
        case .forOfStatement:
            checkForOfStatement(node)
        case .continueStatement, .breakStatement:
            checkBreakOrContinueStatement(node)
        case .returnStatement:
            checkReturnStatement(node)
        case .withStatement:
            checkWithStatement(node)
        case .switchStatement:
            checkSwitchStatement(node)
        case .labeledStatement:
            checkLabeledStatement(node)
        case .throwStatement:
            checkThrowStatement(node)
        case .tryStatement:
            checkTryStatement(node)
        case .variableDeclaration:
            checkVariableDeclaration(node)
        case .bindingElement:
            checkBindingElement(node)
        case .classDeclaration:
            checkClassDeclaration(node)
        case .interfaceDeclaration:
            checkInterfaceDeclaration(node)
        case .typeAliasDeclaration, .jsTypeAliasDeclaration:
            checkTypeAliasDeclaration(node)
        case .enumDeclaration:
            checkEnumDeclaration(node)
        case .enumMember:
            checkEnumMember(node)
        case .moduleDeclaration:
            checkModuleDeclaration(node)
        case .importDeclaration, .jsImportDeclaration:
            checkImportDeclaration(node)
        case .importEqualsDeclaration:
            checkImportEqualsDeclaration(node)
        case .exportDeclaration:
            checkExportDeclaration(node)
        case .exportAssignment:
            checkExportAssignment(node)
        case .emptyStatement:
            checkGrammarStatementInAmbientContext(node)
        case .debuggerStatement:
            checkGrammarStatementInAmbientContext(node)
        case .missingDeclaration:
            checkMissingDeclaration(node)
        case .jsDocNonNullableType, .jsDocNullableType, .jsDocAllType, .jsDocTypeLiteral:
            checkJSDocType(node)
        default:
            break
        }
    }

    func checkSourceElementUnreachable(_ node: Node) -> Bool {
        if !isPotentiallyExecutableNode(node) {
            return false
        }
        if reportedUnreachableNodes.contains(node) {
            return true
        }
        if !isSourceElementUnreachable(node) {
            return false
        }
        reportedUnreachableNodes.insert(node)
        let sourceFile = node.sourceFile
        var startNode = node
        var endNode = node
        let parent = node.parent
        if parent.canHaveStatements {
            let statements = parent.statements.nodes
            if case let offset = statements.index(of: node), offset >= 0 {
                // Scan backwards to find the first unreachable unreported node;
                // this may happen when producing region diagnostics where not all nodes
                // will have been visited.
                // TODO: enable this code once we support region diagnostics again.
                let first = offset
                // for i := offset - 1; i >= 0; i-- {
                // 	prevNode := statements[i]
                // 	if !ast.IsPotentiallyExecutableNode(prevNode) || c.reportedUnreachableNodes.Has(prevNode) || !c.isSourceElementUnreachable(prevNode) {
                // 		break
                // 	}
                // 	firstUnreachableIndex = i
                // 	c.reportedUnreachableNodes.Add(prevNode)
                // }
                var last = offset
                for i in offset + 1..<max(offset + 1, statements.count) {
                    let nextNode = statements[i]
                    if !isPotentiallyExecutableNode(nextNode) || !isSourceElementUnreachable(nextNode) {
                        break
                    }
                    last = i
                    reportedUnreachableNodes.insert(nextNode)
                }
                startNode = statements[first]
                endNode = statements[last]
            }
        }
        let start = skipTrivia(sourceFile.source, startNode.pos)
        let diagnostic: Diagnostic! = newDiagnostic(sourceFile, TextRange(start, endNode.end), .unreachable_code_detected)
        addErrorOrSuggestion(compilerOptions.allowUnreachableCode == .false, diagnostic)
        return true
    }

    func isSourceElementUnreachable(_ node: Node) -> Bool {
        // Precondition: ast.IsPotentiallyExecutableNode is true
        if node.flags.has(.unreachable) {
            // The binder has determined that this code is unreachable.
            // Ignore const enums unless preserveConstEnums is set.
            switch node.kind {
            case .enumDeclaration:
                return !isEnumConst(node) || compilerOptions.shouldPreserveConstEnums()
            case .moduleDeclaration:
                return isInstantiatedModule(node, compilerOptions.shouldPreserveConstEnums())
            default:
                return true
            }
        } else if case let flowNode = node.flowNodeData.flowNode, flowNode.exists {
            // For code the binder doesn't know is unreachable, use control flow / types.
            return !isReachableFlowNode(flowNode)
        }
        return false
    }

    // Function and class expression bodies are checked after all statements in the enclosing body. This is
    // to ensure constructs like the following are permitted:
    //
    //	const foo = function () {
    //	   const s = foo();
    //	   return "hello";
    //	}
    //
    // Here, performing a full type check of the body of the function expression whilst in the process of
    // determining the type of foo would cause foo to be given type any because of the recursive reference.
    // Delaying the type check of the body ensures foo has been assigned a type.
    func checkNodeDeferred(_ node: Node) {
        let enclosingFile = node.sourceFile
        let links = sourceFileLinks.get(enclosingFile)
        if !links.typeChecked {
            links.deferredNodes.insert(node)
        }
    }

    func checkDeferredNodes(_ context: SourceFileNode) {
        let links = sourceFileLinks.get(context)
        for node in links.deferredNodes {
            if isCanceled() {
                break
            }
            checkDeferredNode(node)
        }
        links.deferredNodes.discard()
        links.deferredNodes = HandleSet<Node>.make()
    }

    func checkDeferredNode(_ node: Node) {
        let saveCurrentNode = currentNode
        currentNode = node
        instantiationCount = 0
        switch node.kind {
        case .callExpression, .newExpression, .taggedTemplateExpression, .decorator, .jsxOpeningElement:
            // These node kinds are deferred checked when overload resolution fails. To save on work,
            // we ensure the arguments are checked just once in a deferred way.
            resolveUntypedCall(node)
        case .functionExpression, .arrowFunction, .methodDeclaration, .methodSignature:
            checkFunctionExpressionOrObjectLiteralMethodDeferred(node)
        case .getAccessor, .setAccessor:
            checkAccessorDeclaration(node)
        case .classExpression:
            checkClassExpressionDeferred(node)
        case .typeParameter:
            checkTypeParameterDeferred(node)
        case .jsxSelfClosingElement:
            checkJsxSelfClosingElementDeferred(node)
        case .jsxElement:
            checkJsxElementDeferred(node)
        case .typeAssertionExpression, .asExpression:
            checkAssertionDeferred(node)
        case .voidExpression:
            checkExpression(node.expression)
        case .binaryExpression:
            if isInstanceOfExpression(node) {
                resolveUntypedCall(node)
            }
        case .objectLiteralExpression, .jsxAttributes:
            checkContextualDeprecations(node)
        default:
            break
        }
        currentNode = saveCurrentNode
    }

    func checkJSDocComments(_ node: Node) {
        for comment in node.comment.nodes {
            checkJSDocComment(comment)
        }
    }

    func checkJSDocComment(_ node: Node) {
        // This performs minimal checking of JSDoc nodes to ensure that @link references to entities are recorded
        // for purposes of checking unused identifiers.
        switch node.kind {
        case .jsDocLink, .jsDocLinkCode, .jsDocLinkPlain:
            resolveJSDocMemberName(node.name)
        default:
            break
        }
    }

    @discardableResult
    func resolveJSDocMemberName(_ name: Node) -> Symbol {
        if name.exists && isEntityName(name) {
            let meaning = SymbolFlags.type | .namespace | .value
            if case let symbol = resolveEntityName(name, meaning, true, true, getHostSignatureFromJSDoc(name)), symbol.exists {
                return symbol
            }
            if name.kind == .qualifiedName {
                if case let symbol = resolveJSDocMemberName(name.asQualifiedName.left), symbol.exists {
                    var t: Type = .none
                    if symbol.flags.has(.value) {
                        let proto = getPropertyOfType(getTypeOfSymbol(symbol), SymbolName.prototype)
                        if proto.exists {
                            t = getTypeOfSymbol(proto)
                        }
                    }
                    if t.isNone {
                        t = getDeclaredTypeOfSymbol(symbol)
                    }
                    return getPropertyOfType(t, name.asQualifiedName.right.text)
                }
            }
        }
        return .none
    }

    func checkJSDocType(_ node: Node) {
        checkJSDocTypeIsInJsFile(node)
        node.forEachChild(checkSourceElement)
    }

    func checkJSDocTypeIsInJsFile(_ node: Node) {
        if !node.isInJavaScriptFile {
            if node.kind == .jsDocNonNullableType || node.kind == .jsDocNullableType {
                let token = node.kind == .jsDocNonNullableType ? Text("!") : Text("?")
                let postfix = node.pos == node.type.pos
                let message: Message! = postfix ? .x_0_at_the_end_of_a_type_is_not_valid_TypeScript_syntax_Did_you_mean_to_write_1 : .x_0_at_the_start_of_a_type_is_not_valid_TypeScript_syntax_Did_you_mean_to_write_1
                var t = getTypeFromTypeNode(node.type)
                if node.kind == .jsDocNullableType && t != neverType && t != voidType {
                    t = getNullableType(t, postfix ? .undefined : .nullable)
                }
                grammarErrorOnNode(node, message, [.string(token), .string(typeToString(t))])
            } else {
                grammarErrorOnNode(node, .jSDoc_types_can_only_be_used_inside_documentation_comments)
            }
        }
    }
}
