/// Works out constant expressions: initializers of enum members, template literals and conditions.
extension Checker {
    func evaluate(_ expression: Node, _ location: Node) -> EvaluationResult {
        // Assertions such as `"one" as any` are left alone, so these have no value. Babel does the same,
        // and the errors for isolated modules are there to warn about what Babel cannot do.
        let expression = skipOuterExpressions(expression, .parentheses)
        switch expression.kind {
        case .prefixUnaryExpression:
            return evaluatePrefix(expression.asPrefixUnaryExpression, location)
        case .binaryExpression:
            return evaluateBinary(expression.asBinaryExpression, location)
        case .stringLiteral, .noSubstitutionTemplateLiteral:
            return EvaluationResult(value: .string(expression.text), isSyntacticallyString: true)
        case .templateExpression:
            return evaluateTemplate(expression.asTemplateExpression, location)
        case .numericLiteral:
            return EvaluationResult(value: .number(Double(javaScript: expression.text)))
        case .identifier:
            return evaluateEntity(expression, location)
        case .elementAccessExpression, .propertyAccessExpression:
            return isEntityNameExpression(expression.expression) ? evaluateEntity(expression, location) : EvaluationResult()
        default:
            return EvaluationResult()
        }
    }

    private func evaluatePrefix(_ expression: PrefixUnaryExpression, _ location: Node) -> EvaluationResult {
        let operand = evaluate(expression.operand, location)
        var result = EvaluationResult(resolvedOtherFiles: operand.resolvedOtherFiles,
                                      hasExternalReferences: operand.hasExternalReferences)
        guard case .number(let number) = operand.value else { return result }
        switch expression.operatorKind {
        case .plusToken: result.value = .number(number)
        case .minusToken: result.value = .number(-number)
        case .tildeToken: result.value = .number(number.bitwiseNOT)
        default: break
        }
        return result
    }

    private func evaluateBinary(_ expression: BinaryExpression, _ location: Node) -> EvaluationResult {
        let left = evaluate(expression.left, location)
        let right = evaluate(expression.right, location)
        let isPlus = expression.operatorToken.kind == .plusToken
        var result = EvaluationResult(
            isSyntacticallyString: isPlus && (left.isSyntacticallyString || right.isSyntacticallyString),
            resolvedOtherFiles: left.resolvedOtherFiles || right.resolvedOtherFiles,
            hasExternalReferences: left.hasExternalReferences || right.hasExternalReferences)
        if case .number(let a) = left.value, case .number(let b) = right.value {
            result.value = Self.calculate(a, expression.operatorToken.kind, b).map(LiteralValue.number) ?? .none
        } else if isPlus, let a = left.value.concatenable, let b = right.value.concatenable {
            result.value = .string(a + b)
        }
        return result
    }

    private static func calculate(_ a: Double, _ operation: Kind, _ b: Double) -> Double? {
        switch operation {
        case .barToken: a.bitwiseOR(b)
        case .ampersandToken: a.bitwiseAND(b)
        case .caretToken: a.bitwiseXOR(b)
        case .greaterThanGreaterThanToken: a.signedRightShift(b)
        case .greaterThanGreaterThanGreaterThanToken: a.unsignedRightShift(b)
        case .lessThanLessThanToken: a.leftShift(b)
        case .asteriskToken: a * b
        case .slashToken: a / b
        case .plusToken: a + b
        case .minusToken: a - b
        case .percentToken: a.remainder(b)
        case .asteriskAsteriskToken: a.exponentiate(b)
        default: nil
        }
    }

    private func evaluateTemplate(_ template: TemplateExpression, _ location: Node) -> EvaluationResult {
        var text = TextBuilder()
        text.append(template.head.text)
        var result = EvaluationResult(isSyntacticallyString: true)
        for span in template.templateSpans.nodes {
            let part = evaluate(span.expression, location)
            if part.value.isNone { return EvaluationResult(isSyntacticallyString: true) }
            text.append(part.value.converted)
            text.append(span.asTemplateSpan.literal.text)
            result.resolvedOtherFiles = result.resolvedOtherFiles || part.resolvedOtherFiles
            result.hasExternalReferences = result.hasExternalReferences || part.hasExternalReferences
        }
        result.value = .string(text.text)
        return result
    }
}

extension LiteralValue {
    /// This as JavaScript writes it when it converts it to a string.
    var converted: Text {
        switch self {
        case .none: fatalError("There is no value to convert")
        case .string(let text): text
        case .number(let number): Text(number: number)
        case .bigInt(let value): value.text
        case .bool(let value): Text(value ? "true" : "false")
        }
    }

    /// This as a part of a string made with `+`, which only strings and numbers can be here.
    fileprivate var concatenable: Text? {
        switch self {
        case .string, .number: converted
        default: nil
        }
    }

    var isTruthy: Bool {
        switch self {
        case .none: fatalError("There is no value to test")
        case .string(let text): !text.isEmpty
        case .number(let number): number != 0 && !number.isNaN
        case .bigInt(let value): value != BigIntText()
        case .bool(let value): value
        }
    }
}
