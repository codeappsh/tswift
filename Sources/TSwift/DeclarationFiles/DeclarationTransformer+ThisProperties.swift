extension DeclarationTransformer {
    func visitThisPropertyAssignments(_ node: Node) -> Node {
        var thisTarget: Node = .none
        var isStatic = false
        let thisContainer = getThisContainer(node, false, false)
        thisTarget = thisContainer.parent
        if thisTarget.isNone {
            return node  // thisContainer was source file, can't have expando-this
        }
        if hasStaticModifier(thisContainer) || thisContainer.kind == .classStaticBlockDeclaration {
            isStatic = true
        }
        if thisTarget != enclosingDeclaration {
            return node  // stop searching within new `this` contexts
        }
        caseBlock: switch getAssignmentDeclarationKind(node) {
        case .thisProperty:
            var name = getNameOfDeclaration(node)
            let base = resolver.getReferencedMemberValueDeclaration(node)
            let key = getThisPropertyAssignmentKey(name, node, isStatic)
            if base.isNone || seenProperties.contains(key) {
                break
            }
            seenProperties.insert(key)
            // problem: this prop might be overriding a prop from a base type. The checker has special bails for override compat comparisons for binary expression properties,
            // but what we transform to won't - so we either need to match the base type (for example, if it's a getter/setter) or emit nothing
            // See `checkKindsOfPropertyMemberOverrides` in the checker for what we're trying to satisfy here
            if thisTarget.classLikeData.heritageClauses.exists && !thisTarget.classLikeData.heritageClauses.nodes.isEmpty && !isClassExtendingNull(thisTarget) {
                // there is a base type any assignments might be "from"
                tracker.reportInferenceFallback(thisTarget)  // Add an isolated declarations error on this class - we can't know how to transform this prop into an assignment without referring to type information
                if resolver.isThisPropertyAssignmentDeclarationRedundant(node) {
                    break caseBlock  // skip assignments whose member is already provided by an `extends` base type (an inherited accessor/method, or an identical inherited property)
                    // TODO: If the property has an explicit `@type` annotation, we should probably emit it (maybe with an `override` modifier) instead of skipping it
                }
            }
            var modifierFlags = ensureModifierFlags(node)
            if isStatic {
                modifierFlags |= .static
            }
            var mods: NodeList = .none
            if modifierFlags != .none {
                mods = f.makeModifierList(createModifiersFromModifierFlags(modifierFlags, { f.makeModifier($0) }))
            }
            if hasDynamicName(node) {
                if !isSimpleInlineableExpression(name) {
                    break  // Member either becomes an index signature or is a reassignment
                }
                checkName(node)
                name = f.makeComputedPropertyName(expression: name)  // Convert `this[foo] = expr` to `[foo]: Type`
            }
            if getTextOfPropertyName(name) == "constructor" {
                break  // `constructor` is a builtin class member, not allowed to redeclare it
            }
            if name.kind == .identifier && !isIdentifierText(name.text, .standard) {
                name = f.makeStringLiteral(text: name.text, tokenFlags: .none)
            }
            let prop = f.makePropertyDeclaration(modifiers: mods, name: name, postfixToken: .none, type: ensureType(node, false), initializer: .none)
            if node.parent.kind == .expressionStatement {
                preserveJsDoc(prop, node.parent)
            }
            thisPropertyAssignmentsCollected.append(prop)
        default:
            break
        }
        return thisPropertyVisitor.visitEachChild(node)
    }

    // collectThisPropertyAssignments finds `this.x = expr` assignments in constructors, methods, and static blocks
    // of JS classes and synthesizes PropertyDeclaration nodes for each unique property name.
    func collectThisPropertyAssignments(_ classNode: Node) -> Slice<Node> {
        let members = classNode.classLikeData.members
        var seen: Set<ThisPropertyAssignmentKey> = []
        // Pre-populate seen with existing direct member nodes to avoid duplicates
        for member in members.nodes {
            if member.name.exists {
                let isStatic = TSwift.isStatic(member)
                seen.insert(getThisPropertyAssignmentKey(member.name, member, isStatic))
            }
        }
        seenProperties = seen
        defer { seenProperties.removeAll() }
        thisPropertyAssignmentsCollected = Slice<Node>.empty
        defer {
            thisPropertyAssignmentsCollected = .none
        }
        for n in members.nodes {
            _ = thisPropertyVisitor.visitEachChild(n)
        }
        return thisPropertyAssignmentsCollected
    }
}

/// Tells apart what is assigned to `this`: by name, or by node if the name has to be computed.
struct ThisPropertyAssignmentKey: Hashable {
    var name = Text.none
    var node = Node.none
    let isStatic: Bool
    let isPrivate: Bool
}

func getThisPropertyAssignmentKey(_ name: Node, _ node: Node, _ isStatic: Bool) -> ThisPropertyAssignmentKey {
    let isPrivate = name.kind == .privateIdentifier
    if name.exists && !isDynamicName(name) {
        if case let (nameText, ok) = tryGetTextOfPropertyName(name), ok {
            return ThisPropertyAssignmentKey(name: nameText, isStatic: isStatic, isPrivate: isPrivate)
        }
    }
    return ThisPropertyAssignmentKey(node: node, isStatic: isStatic, isPrivate: isPrivate)
}

func isClassExtendingNull(_ node: Node) -> Bool {
    if node.isNone {
        return false
    }
    let extendsClause = getHeritageClause(node, .extendsKeyword)
    if extendsClause.isNone {
        return false
    }
    let types = extendsClause.asHeritageClause.types
    if types.isNone || types.nodes.count != 1 {
        return false
    }
    let expr = types.nodes[0].asExpressionWithTypeArguments.expression
    return expr.exists && expr.kind == .nullKeyword
}
