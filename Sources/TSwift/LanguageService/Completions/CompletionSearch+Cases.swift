/// The cases of a `switch`.
extension CompletionSearch {
    /// The values that the cases of a `switch` have, other than the one that is being typed.
    func usedCaseValues(_ block: Node) -> Set<LiteralValue> {
        var used: Set<LiteralValue> = []
        for clause in block.asCaseBlock.clauses.nodes where clause.kind == .caseClause {
            let value = clause.expression.skippingParentheses
            switch value.kind {
            case .stringLiteral, .noSubstitutionTemplateLiteral: used.insert(.string(value.text))
            case .numericLiteral: used.insert(.number(Double(javaScript: value.text)))
            case .bigIntLiteral: used.insert(.bigInt(BigIntText(literal: value.text)))
            default:
                let symbol = checker.getSymbolAtLocation(clause.expression, true)
                guard symbol.exists, symbol.valueDeclaration.exists, symbol.valueDeclaration.kind == .enumMember else { continue }
                used.insert(checker.getConstantValue(symbol.valueDeclaration))
            }
        }
        used.remove(.none)
        return used
    }

    func usedCases(_ clause: Node) -> Set<Text> { Set(usedCaseValues(clause.parent).filter { $0.textIfAny.1 }.map(\.text)) }

    /// Leaves out what other cases of the same `switch` have.
    func removeUsedCases() {
        let clause = findAncestor(contextToken) { $0.kind == .caseClause }
        guard clause.exists, contextToken.kind == .caseKeyword || isNodeDescendantOf(contextToken, clause.expression) else { return }
        let used = usedCaseValues(clause.parent)
        literals.removeAll { used.contains($0) }
        candidates.removeAll {
            let declaration = $0.symbol.valueDeclaration
            return declaration.exists && declaration.kind == .enumMember && used.contains(checker.getConstantValue(declaration))
        }
    }

    /// One item that writes all the cases that are missing.
    var missingCases: CompletionItem? {
        guard contextToken.exists, !isAfterOpenTag, !isAfterDot, !isAfterQuestionDot else { return nil }
        let block = findAncestor(contextToken) { $0.kind == .caseBlock }
        guard block.exists else { return nil }
        let type = checker.getTypeAtLocation(block.parent.expression)
        guard type.exists, type.isUnion, type.types.every({ $0.isStringLiteral || $0.isNumberLiteral || $0.isBigIntLiteral || $0.isEnumLiteral }) else { return nil }
        var used = usedCaseValues(block)
        var cases: [String] = []
        for type in type.types {
            let isEnum = type.isEnumLiteral
            let value = !isEnum ? type.value : type.symbol.valueDeclaration.exists ? checker.getConstantValue(type.symbol.valueDeclaration) : .none
            if value.exists, !used.insert(value).inserted { continue }
            guard let text = isEnum ? enumMember(type.symbol, block) : text(ofCase: value) else { return nil }
            cases.append("case \(text):")
        }
        guard let first = cases.first else { return nil }
        var item = CompletionItem(label: first + " ...", kind: .snippet, rank: .global)
        item.insertText = cases.joined(separator: "\n")
        return item
    }

    private func text(ofCase value: LiteralValue) -> String? {
        switch value {
        case .string(let text): quoted(text).string
        case .bool(let value): value ? "true" : "false"
        case .none: nil
        default: valueToString(value).string
        }
    }

    /// Nothing if the enum has to be imported first.
    private func enumMember(_ symbol: Symbol, _ block: Node) -> String? {
        guard checker.isSymbolAccessible(symbol.parent, block, .value, false).accessibility == .accessible else { return nil }
        return checker.symbolToStringEx(symbol, block, .value, .allowAnyNodeKind).string
    }
}
