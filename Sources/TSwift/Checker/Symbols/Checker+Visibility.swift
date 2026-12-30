extension Checker {
    func isDeclarationVisible(_ node: Node) -> Bool {
        if !isParseTreeNode(node) {
            return false
        }
        if node.isNone {
            return false
        }
        let links = declarationVisibility.get(node)
        if links.isVisible == .unknown {
            if determineIfDeclarationIsVisible(node) {
                links.isVisible = .true
            } else {
                links.isVisible = .false
            }
        }
        return links.isVisible == .true
    }

    func determineIfDeclarationIsVisible(_ node: Node) -> Bool {
        switch node.kind {
        case .jsDocCallbackTag, .jsDocTypedefTag:
            // Top-level jsdoc type aliases are considered exported
            // First parent is comment node, second is hosting declaration or token; we only care about those tokens or declarations whose parent is a source file
            return node.parent.exists && node.parent.parent.exists && node.parent.parent.parent.exists && node.parent.parent.parent.kind == .sourceFile
        case .bindingElement:
            return isDeclarationVisible(node.parent.parent)
        case .variableDeclaration, .moduleDeclaration, .classDeclaration, .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .functionDeclaration, .enumDeclaration, .importEqualsDeclaration:
            if node.kind == .variableDeclaration {
                if isBindingPattern(node.name) && node.name.elements.nodes.isEmpty {
                    // If the binding pattern is empty, this variable declaration is not visible
                    return false
                }
                // falls through
            }
            // External module augmentation is always visible
            // A @typedef at top-level in an external module is always visible
            if isExternalModuleAugmentation(node) || isImplicitlyExportedJSDocDeclaration(node) {
                return true
            }
            let parent = getDeclarationContainer(node)
            // If the node is not exported or it is not ambient module element (except import declaration)
            if !getCombinedModifierFlagsCached(node).has(.export) && !(node.kind != .importEqualsDeclaration && parent.kind != .sourceFile && parent.flags.has(.ambient)) {
                return isGlobalSourceFile(parent)
            }
            // Exported members/ambient module elements (exception import declaration) are visible if parent is visible
            return isDeclarationVisible(parent)
        case .propertyDeclaration, .propertySignature, .getAccessor, .setAccessor, .methodDeclaration, .methodSignature:
            if !getEffectiveDeclarationFlags(node, .private | .protected).isEmpty {
                // Private/protected properties/methods are not visible
                return false
            }
            // Public properties/methods are visible if its parents are visible, so:
            return isDeclarationVisible(node.parent)
        case .constructor, .constructSignature, .callSignature, .indexSignature, .parameter, .moduleBlock, .functionType, .constructorType, .typeLiteral, .typeReference, .arrayType, .tupleType, .unionType, .intersectionType, .parenthesizedType, .namedTupleMember:
            return isDeclarationVisible(node.parent)
        // Default binding, import specifier and namespace import is visible
        // only on demand so by default it is not visible
        case .importClause, .namespaceImport, .importSpecifier:
            return false
        // Type parameters are always visible
        case .typeParameter:
            return true
        // Source file and namespace export are always visible
        case .sourceFile, .namespaceExportDeclaration:
            return true
        // Export assignments do not create name bindings outside the module
        case .exportAssignment:
            return false
        // An `export {X}` (without a module specifier) is itself a visible re-export of
        // the named binding; it contributes to the symbol's external visibility.
        case .exportSpecifier:
            let exportDecl = node.parent.parent
            if exportDecl.kind == .exportDeclaration && exportDecl.asExportDeclaration.moduleSpecifier.isNone {
                return isDeclarationVisible(exportDecl.parent)
            }
            return false
        default:
            return false
        }
    }

    func isEntityNameVisible(_ entityName: Node, _ enclosingDeclaration: Node, _ shouldComputeAliasToMakeVisible: Bool) -> SymbolAccessibilityResult {
        if !isParseTreeNode(entityName) {
            return SymbolAccessibilityResult.make(accessibility: .notAccessible)
        }
        let meaning = getMeaningOfEntityNameReference(entityName)
        let firstIdentifier = getFirstIdentifier(entityName)
        let symbol = resolveName(enclosingDeclaration, firstIdentifier.text, meaning, nil, false, false)
        if symbol.exists && symbol.flags.has(.typeParameter) && meaning.has(.type) {
            return SymbolAccessibilityResult.make(accessibility: .accessible)
        }
        if symbol.isNone && isThisIdentifier(firstIdentifier) {
            let sym = getSymbolOfDeclaration(getThisContainer(firstIdentifier, false, false))
            if isSymbolAccessible(sym, enclosingDeclaration, meaning, false).accessibility == .accessible {
                return SymbolAccessibilityResult.make(accessibility: .accessible)
            }
        }
        if symbol.isNone {
            return SymbolAccessibilityResult.make(accessibility: .notResolved, errorSymbolName: firstIdentifier.text, errorNode: firstIdentifier)
        }
        let visible = hasVisibleDeclarations(symbol, shouldComputeAliasToMakeVisible)
        if visible.exists {
            return visible
        }
        return SymbolAccessibilityResult.make(accessibility: .notAccessible, errorSymbolName: firstIdentifier.text, errorNode: firstIdentifier)
    }

    func hasVisibleDeclarations(_ symbol: Symbol, _ shouldComputeAliasToMakeVisible: Bool) -> SymbolAccessibilityResult {
        var aliasesToMakeVisible = Slice<Node>.none
        var addVisibleAlias: ((Node, Node) -> Void)!
        if shouldComputeAliasToMakeVisible {
            addVisibleAlias = { (declaration: Node, aliasingStatement: Node) -> Void in
                self.declarationVisibility.get(declaration).isVisible = .true
                aliasesToMakeVisible.append(aliasingStatement)
            }
        } else {
            addVisibleAlias = noopAddVisibleAlias
        }
        for declaration in symbol.declarationList {
            if declaration.kind == .identifier {
                continue
            }
            if !isDeclarationVisible(declaration) {
                // Mark the unexported alias as visible if its parent is visible
                // because these kind of aliases can be used to name types in declaration file
                let anyImportSyntax = getAnyImportSyntax(declaration)
                if anyImportSyntax.exists && !hasSyntacticModifier(anyImportSyntax, .export) && isDeclarationVisible(anyImportSyntax.parent) {
                    addVisibleAlias(declaration, anyImportSyntax)
                    continue
                }
                if declaration.kind == .variableDeclaration && declaration.parent.parent.kind == .variableStatement && !hasSyntacticModifier(declaration.parent.parent, .export) && isDeclarationVisible(declaration.parent.parent.parent) {
                    addVisibleAlias(declaration, declaration.parent.parent)
                    continue
                }
                if isLateVisibilityPaintedStatement(declaration) && !hasSyntacticModifier(declaration, .export) && isDeclarationVisible(declaration.parent) {
                    addVisibleAlias(declaration, declaration)
                    continue
                }
                if declaration.kind == .bindingElement {
                    if symbol.flags.has(.alias) && declaration.isInJavaScriptFile && declaration.parent.exists && declaration.parent.parent.exists && declaration.parent.parent.kind == .variableDeclaration && declaration.parent.parent.parent.parent.exists && declaration.parent.parent.parent.parent.kind == .variableStatement && !hasSyntacticModifier(declaration.parent.parent.parent.parent, .export) && declaration.parent.parent.parent.parent.parent.exists && isDeclarationVisible(declaration.parent.parent.parent.parent.parent) {
                        addVisibleAlias(declaration, declaration.parent.parent.parent.parent)
                        continue
                    }
                    if symbol.flags.has(.blockScopedVariable) {
                        let rootDeclaration = walkUpBindingElementsAndPatterns(declaration)
                        if rootDeclaration.kind == .parameter {
                            return .none
                        }
                        let variableStatement = rootDeclaration.parent.parent
                        if !(variableStatement.kind == .variableStatement) {
                            return .none
                        }
                        if hasSyntacticModifier(variableStatement, .export) {
                            continue  // no alias to add, already exported
                        }
                        if !isDeclarationVisible(variableStatement.parent) {
                            return .none  // not visible
                        }
                        addVisibleAlias(declaration, variableStatement)
                        continue
                    }
                }
                // Declaration is not visible
                return .none
            }
        }
        return SymbolAccessibilityResult.make(accessibility: .accessible, aliasesToMakeVisible: aliasesToMakeVisible)
    }

    func requiresAddingImplicitUndefined(_ declaration: Node, _ symbol: Symbol, _ enclosingDeclaration: Node) -> Bool {
        var symbol = symbol
        if !isParseTreeNode(declaration) {
            return false
        }
        switch declaration.kind {
        case .propertyDeclaration, .propertySignature, .jsDocPropertyTag:
            if symbol.isNone {
                symbol = getSymbolOfDeclaration(declaration)
            }
            let t = getTypeOfSymbol(symbol)
            mappedSymbolLinks.has(symbol)
            return symbol.flags.has(.property) && symbol.flags.has(.optional) && isOptionalDeclaration(declaration) && reverseMappedSymbolLinks.has(symbol) && reverseMappedSymbolLinks.get(symbol).mappedType.exists && containsNonMissingUndefinedType(self, t)
        case .parameter, .jsDocParameterTag:
            return requiresAddingImplicitUndefinedWorker(declaration, enclosingDeclaration)
        default:
            fatalError("Node cannot possibly require adding undefined")
        }
    }

    func requiresAddingImplicitUndefinedWorker(_ parameter: Node, _ enclosingDeclaration: Node) -> Bool {
        return (isRequiredInitializedParameter(parameter, enclosingDeclaration) || isOptionalUninitializedParameterProperty(parameter)) && !declaredParameterTypeContainsUndefined(parameter)
    }

    func declaredParameterTypeContainsUndefined(_ parameter: Node) -> Bool {
        // typeNode := getNonlocalEffectiveTypeAnnotationNode(parameter); // !!! JSDoc Support
        let typeNode = parameter.type
        if typeNode.isNone {
            return false
        }
        let t = getTypeFromTypeNode(typeNode)
        // allow error type here to avoid confusing errors that the annotation has to contain undefined when it does in cases like this:
        //
        // export function fn(x?: Unresolved | undefined): void {}
        return isErrorType(t) || containsUndefinedType(t)
    }

    func isOptionalUninitializedParameterProperty(_ parameter: Node) -> Bool {
        return strictNullChecks && isOptionalParameter(parameter) && parameter.initializer.isNone && hasSyntacticModifier(parameter, .parameterPropertyModifier)
    }

    func isRequiredInitializedParameter(_ parameter: Node, _ enclosingDeclaration: Node) -> Bool {
        if !strictNullChecks || isOptionalParameter(parameter) || parameter.initializer.isNone {
            return false
        }
        if hasSyntacticModifier(parameter, .parameterPropertyModifier) {
            return enclosingDeclaration.exists && isFunctionLikeDeclaration(enclosingDeclaration)
        }
        return true
    }
}

func getMeaningOfEntityNameReference(_ entityName: Node) -> SymbolFlags {
    // get symbol of the first identifier of the entityName
    if entityName.parent.kind == .typeQuery || entityName.parent.kind == .expressionWithTypeArguments && !isPartOfTypeNode(entityName.parent) || entityName.parent.kind == .computedPropertyName || entityName.parent.kind == .typePredicate && entityName.parent.asTypePredicateNode.parameterName == entityName || entityName.parent.kind == .binaryExpression {
        // Typeof value
        return .value | .exportValue
    }
    if entityName.kind == .qualifiedName || entityName.kind == .propertyAccessExpression || entityName.parent.kind == .importEqualsDeclaration || (entityName.parent.kind == .qualifiedName && entityName.parent.asQualifiedName.left == entityName) || (entityName.parent.kind == .propertyAccessExpression && entityName.parent.expression == entityName) || (entityName.parent.kind == .elementAccessExpression && entityName.parent.expression == entityName) {
        // Left identifier from type reference or TypeAlias
        // Entity name of the import declaration
        return .namespace
    }
    // Type Reference or TypeAlias entity = Identifier
    return .type
}

func noopAddVisibleAlias(_ declaration: Node, _ aliasingStatement: Node) {
}
