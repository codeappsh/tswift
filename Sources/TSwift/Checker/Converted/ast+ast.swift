extension Node {
    var canHaveStatements: Bool {
        switch kind {
        case .sourceFile, .block, .moduleBlock, .caseClause, .defaultClause:
            return true
        default:
            return false
        }
    }

    var isTypeOnly: Bool {
        switch kind {
        case .importEqualsDeclaration:
            return asImportEqualsDeclaration.isTypeOnly
        case .importSpecifier:
            return asImportSpecifier.isTypeOnly
        case .importClause:
            return asImportClause.phaseModifier == .typeKeyword
        case .exportDeclaration:
            return asExportDeclaration.isTypeOnly
        case .exportSpecifier:
            return asExportSpecifier.isTypeOnly
        default:
            break
        }
        return false
    }

    var propertyNameOrName: Node {
        var name = propertyName
        if name.isNone {
            name = self.name
        }
        return name
    }

    var decorators: Slice<Node> {
        if modifiers.isNone {
            return .none
        }
        return modifiers.nodes.filtered({ $0.kind == .decorator })
    }
}

func isTypeOrJSTypeAliasDeclaration(_ node: Node) -> Bool {
    return node.kind == .typeAliasDeclaration || node.kind == .jsTypeAliasDeclaration
}

func isImportDeclarationOrJSImportDeclaration(_ node: Node) -> Bool {
    return node.kind == .importDeclaration || node.kind == .jsImportDeclaration
}

func isWriteAccess(_ node: Node) -> Bool {
    return accessKind(node) != .read
}

func isWriteOnlyAccess(_ node: Node) -> Bool {
    return accessKind(node) == .write
}

func isDeclarationNode(_ node: Node) -> Bool {
    return node.declarationData.exists
}

func accessKind(_ node: Node) -> Int {
    let parent = node.parent
    if parent.isNone {
        return .read
    }
    switch parent.kind {
    case .parenthesizedExpression:
        return accessKind(parent)
    case .prefixUnaryExpression:
        let `operator` = parent.asPrefixUnaryExpression.operatorKind
        if `operator` == .plusPlusToken || `operator` == .minusMinusToken {
            return .readWrite
        }
        return .read
    case .postfixUnaryExpression:
        let `operator` = parent.asPostfixUnaryExpression.operatorKind
        if `operator` == .plusPlusToken || `operator` == .minusMinusToken {
            return .readWrite
        }
        return .read
    case .binaryExpression:
        if parent.asBinaryExpression.left == node {
            let `operator` = parent.asBinaryExpression.operatorToken
            if `operator`.kind.isAssignmentOperator {
                if `operator`.kind == .equalsToken {
                    return .write
                }
                return .readWrite
            }
        }
        return .read
    case .propertyAccessExpression:
        if parent.asPropertyAccessExpression.name != node {
            return .read
        }
        return accessKind(parent)
    case .propertyAssignment:
        let parentAccess = accessKind(parent.parent)
        // In `({ x: varname }) = { x: 1 }`, the left `x` is a read, the right `x` is a write.
        if node == parent.asPropertyAssignment.name {
            return reverseAccessKind(parentAccess)
        }
        return parentAccess
    case .shorthandPropertyAssignment:
        // Assume it's the local variable being accessed, since we don't check public properties for --noUnusedLocals.
        if node == parent.asShorthandPropertyAssignment.objectAssignmentInitializer {
            return .read
        }
        return accessKind(parent.parent)
    case .arrayLiteralExpression:
        return accessKind(parent)
    case .forInStatement, .forOfStatement:
        if node == parent.asForInOrOfStatement.initializer {
            return .write
        }
        return .read
    default:
        return .read
    }
}

@discardableResult
func visit(_ v: (Node) -> Bool, _ node: Node) -> Bool {
    if node.exists {
        return v(node)
    }
    return false
}

func visitNodeList(_ v: (Node) -> Bool, _ nodeList: NodeList) -> Bool {
    if nodeList.exists {
        return visitNodes(v, nodeList.nodes)
    }
    return false
}

func reverseAccessKind(_ a: Int) -> Int {
    switch a {
    case .read:
        return .write
    case .write:
        return .read
    case .readWrite:
        return .readWrite
    default:
        break
    }
    fatalError("Unhandled case in reverseAccessKind")
}

func visitNodes(_ v: (Node) -> Bool, _ nodes: Slice<Node>) -> Bool {
    for node in nodes {
        if v(node) {
            return true
        }
    }
    return false
}

extension ModifiersBase {
    // ModifiersBase
    var modifiers: NodeList {
        return modifiers
    }
}

extension SourceFileNode {
    @discardableResult
    func forEachChild(_ v: (Node) -> Bool) -> Bool {
        return visitNodeList(v, statements) || visit(v, endOfFileToken)
    }
}
