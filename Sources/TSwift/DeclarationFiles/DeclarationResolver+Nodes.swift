extension DeclarationResolver {
    // TODO: the emit resolver being responsible for some amount of node construction is a very leaky abstraction,
    // and requires giving it access to a lot of context it's otherwise not required to have, which also further complicates the API
    // and likely reduces performance. There's probably some refactoring that could be done here to simplify this.
    func createReturnTypeOfSignatureDeclaration(_ signatureDeclaration: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker!) -> Node {
        let original = context.parseNode(signatureDeclaration)
        if original.isNone {
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        return nodeBuilder.serializeReturnTypeForSignature(original, enclosingDeclaration, flags, internalFlags, tracker)
    }

    func createTypeParametersOfSignatureDeclaration(_ signatureDeclaration: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker!) -> Slice<Node> {
        let original = context.parseNode(signatureDeclaration)
        if original.isNone {
            return .none
        }
        return nodeBuilder.serializeTypeParametersForSignature(original, enclosingDeclaration, flags, internalFlags, tracker)
    }

    func createTypeOfDeclaration(_ declaration: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker!) -> Node {
        let original = context.parseNode(declaration)
        if original.isNone {
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        // // Get type of the symbol if this is the valid symbol otherwise get type at location
        let symbol = checker.getSymbolOfDeclaration(declaration)
        return nodeBuilder.serializeTypeForDeclaration(declaration, symbol, enclosingDeclaration, flags | .multilineObjectLiterals, internalFlags, tracker)
    }

    func createLiteralConstValue(_ node: Node, _ tracker: SymbolTracker!) -> Node {
        var node = node
        node = context.parseNode(node)
        let t = checker.getTypeOfSymbol(checker.getSymbolOfDeclaration(node))
        if t.isNone {
            return .none  // TODO: How!? Maybe this should be a panic. All symbols should have a type.
        }
        var enumResult: Node = .none
        if t.flags.has(.enumLike) {
            enumResult = nodeBuilder.symbolToExpression(t.symbol, .value, node, .none, .none, tracker)
            // What about regularTrueType/regularFalseType - since those aren't fresh, we never make initializers from them
            // TODO: handle those if this function is ever used for more than initializers in declaration emit
        } else if t == checker.trueType {
            enumResult = f.makeKeywordExpression(.trueKeyword)
        } else if t == checker.falseType {
            enumResult = f.makeKeywordExpression(.falseKeyword)
        }
        if enumResult.exists {
            return enumResult
        }
        if !t.flags.has(.literal) {
            return .none  // non-literal type
        }
        switch t.value {
        case .string(let value):
            return f.makeStringLiteral(text: value, tokenFlags: .none)
        case .number(let value):
            if value.isInfinite {
                if value > 0 {
                    return f.makeIdentifier(text: Text("Infinity"))
                }
                return f.makePrefixUnaryExpression(operatorKind: .minusToken, operand: f.makeIdentifier(text: Text("Infinity")))
            }
            if value.isNaN {
                return f.makeIdentifier(text: Text("NaN"))
            }
            if abs(value) != value {
                // negative
                return f.makePrefixUnaryExpression(operatorKind: .minusToken, operand: f.makeNumericLiteral(text: Text(number: value).dropFirst(1), tokenFlags: .none))
            }
            return f.makeNumericLiteral(text: Text(number: value), tokenFlags: .none)
        case .bigInt(let value):
            return f.makeBigIntLiteral(text: (value.isNegative ? Text("-") : .none) + value.digits + Text("n"), tokenFlags: .none)
        case .bool(let value):
            return f.makeKeywordExpression(value ? .trueKeyword : .falseKeyword)
        default:
            break
        }
        fatalError("unhandled literal const value kind")
    }

    func createTypeOfExpression(_ expression: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker!) -> Node {
        var expression = expression
        expression = context.parseNode(expression)
        if expression.isNone {
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        return nodeBuilder.serializeTypeForExpression(expression, enclosingDeclaration, flags | .multilineObjectLiterals, internalFlags, tracker)
    }

    func createLateBoundIndexSignatures(_ container: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker!) -> Slice<Node> {
        var container = container
        container = context.parseNode(container)
        let sym = container.symbol
        let staticInfos = checker.getIndexInfosOfType(checker.getTypeOfSymbol(sym))
        let instanceIndexSymbol = checker.getIndexSymbol(sym)
        var instanceInfos: Slice<IndexInfo> = .none
        if instanceIndexSymbol.exists {
            let siblingSymbols = checker.getMembersOfSymbol(sym).symbols
            instanceInfos = checker.getIndexInfosOfIndexSymbol(instanceIndexSymbol, siblingSymbols)
        }
        var result: Slice<Node> = .none
        for (i, infoList) in Slice<Slice<IndexInfo>>.of(staticInfos, instanceInfos).enumerated() {
            var isStatic = true
            if i > 0 {
                isStatic = false
            }
            if infoList.isEmpty {
                continue
            }
            for info in infoList {
                if info.declaration.exists {
                    continue
                }
                if info == checker.anyBaseTypeIndexInfo {
                    continue  // inherited, but looks like a late-bound signature because it has no declarations
                }
                if !info.components.isEmpty {
                    let allComponentComputedNamesSerializable = enclosingDeclaration.exists && info.components.every({ c in c.name.exists && c.name.kind == .computedPropertyName && isEntityNameExpression(c.name.expression) && checker.isEntityNameVisible(c.name.expression, enclosingDeclaration, false).accessibility == .accessible })
                    if allComponentComputedNamesSerializable {
                        for c in info.components {
                            if checker.hasLateBindableName(c) {
                                // skip late bound props that contribute to the index signature - they'll be preserved via other means
                                continue
                            }
                            let firstIdentifier = getFirstIdentifier(c.name.expression)
                            let name = checker.resolveName(firstIdentifier, firstIdentifier.text, .value | .exportValue, nil, true, false)
                            if name.exists {
                                tracker.trackSymbol(name, enclosingDeclaration, .value)
                            }
                            var mods: Slice<Node> = isStatic ? .of(f.makeModifier(.staticKeyword)) : .none
                            if info.isReadonly {
                                mods.append(f.makeModifier(.readonlyKeyword))
                            }
                            let decl = f.makePropertyDeclaration(modifiers: mods.exists ? f.makeModifierList(mods) : .none, name: c.name, postfixToken: c.questionToken, type: nodeBuilder.typeToTypeNode(checker.getTypeOfSymbol(c.symbol), enclosingDeclaration, flags, internalFlags, tracker), initializer: .none)
                            result.append(decl)
                        }
                        continue
                    }
                }
                var node = nodeBuilder.indexInfoToIndexSignatureDeclaration(info, enclosingDeclaration, flags, internalFlags, tracker)
                if node.exists && isStatic {
                    var modNodes = Slice<Node>.of(f.makeModifier(.staticKeyword))
                    modNodes.append(contentsOf: node.modifiers.nodes)
                    let mods = f.makeModifierList(modNodes)
                    node = context.update(node.asIndexSignatureDeclaration) { $0.modifiers = mods }
                }
                if node.exists {
                    result.append(node)
                }
            }
        }
        return result
    }

    func tryJSTypeNodeToTypeNode(_ typeNode: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker!) -> Node {
        var typeNode = typeNode
        typeNode = context.parseNode(typeNode)
        return nodeBuilder.tryJSTypeNodeToTypeNode(typeNode, enclosingDeclaration, flags, internalFlags, tracker)
    }
}
