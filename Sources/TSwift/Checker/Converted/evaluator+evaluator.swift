func newEvaluator(_ evaluateEntity: (Node, Node) -> EvaluationResult, _ outerExpressionsToSkip: OuterExpressionKinds) -> (Node, Node) -> EvaluationResult {
    var evaluate: (Node, Node) -> EvaluationResult
    evaluate = { (expr: Node, location: Node) -> EvaluationResult in
        var expr = expr
        var isSyntacticallyString = false
        var resolvedOtherFiles = false
        var hasExternalReferences = false
        // It's unclear when/whether we should consider skipping other kinds of outer expressions.
        // Type assertions intentionally break evaluation when evaluating literal types, such as:
        //     type T = `one ${"two" as any} three`; // string
        // But it's less clear whether such an assertion should break enum member evaluation:
        //     enum E {
        //       A = "one" as any
        //     }
        // SatisfiesExpressions and non-null assertions seem to have even less reason to break
        // emitting enum members as literals. However, these expressions also break Babel's
        // evaluation (but not esbuild's), and the isolatedModules errors we give depend on
        // our evaluation results, so we're currently being conservative so as to issue errors
        // on code that might break Babel.
        expr = skipOuterExpressions(expr, outerExpressionsToSkip | .parentheses)
        switch expr.kind {
        case .prefixUnaryExpression:
            let result = evaluate(expr.asPrefixUnaryExpression.operand, location)
            resolvedOtherFiles = result.resolvedOtherFiles
            hasExternalReferences = result.hasExternalReferences
            if case let (value, ok) = result.value.numberIfAny, ok {
                switch expr.asPrefixUnaryExpression.operatorKind {
                case .plusToken:
                    return EvaluationResult(value: .number(value), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .minusToken:
                    return EvaluationResult(value: .number(-value), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .tildeToken:
                    return EvaluationResult(value: .number(value.bitwiseNOT), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                default:
                    break
                }
            }
        case .binaryExpression:
            let left = evaluate(expr.asBinaryExpression.left, location)
            let right = evaluate(expr.asBinaryExpression.right, location)
            let `operator` = expr.asBinaryExpression.operatorToken.kind
            isSyntacticallyString = (left.isSyntacticallyString || right.isSyntacticallyString) && expr.asBinaryExpression.operatorToken.kind == .plusToken
            resolvedOtherFiles = left.resolvedOtherFiles || right.resolvedOtherFiles
            hasExternalReferences = left.hasExternalReferences || right.hasExternalReferences
            let (leftNum, leftIsNum) = left.value.numberIfAny
            let (rightNum, rightIsNum) = right.value.numberIfAny
            if leftIsNum && rightIsNum {
                switch `operator` {
                case .barToken:
                    return EvaluationResult(value: .number(leftNum.bitwiseOR(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .ampersandToken:
                    return EvaluationResult(value: .number(leftNum.bitwiseAND(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .greaterThanGreaterThanToken:
                    return EvaluationResult(value: .number(leftNum.signedRightShift(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .greaterThanGreaterThanGreaterThanToken:
                    return EvaluationResult(value: .number(leftNum.unsignedRightShift(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .lessThanLessThanToken:
                    return EvaluationResult(value: .number(leftNum.leftShift(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .caretToken:
                    return EvaluationResult(value: .number(leftNum.bitwiseXOR(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .asteriskToken:
                    return EvaluationResult(value: .number(leftNum * rightNum), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .slashToken:
                    return EvaluationResult(value: .number(leftNum / rightNum), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .plusToken:
                    return EvaluationResult(value: .number(leftNum + rightNum), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .minusToken:
                    return EvaluationResult(value: .number(leftNum - rightNum), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .percentToken:
                    return EvaluationResult(value: .number(leftNum.remainder(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                case .asteriskAsteriskToken:
                    return EvaluationResult(value: .number(leftNum.exponentiate(rightNum)), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
                default:
                    break
                }
            }
            var (leftStr, leftIsStr) = left.value.textIfAny
            var (rightStr, rightIsStr) = right.value.textIfAny
            if (leftIsStr || leftIsNum) && (rightIsStr || rightIsNum) && `operator` == .plusToken {
                if leftIsNum {
                    leftStr = Text(number: leftNum)
                }
                if rightIsNum {
                    rightStr = Text(number: rightNum)
                }
                return EvaluationResult(value: .string(leftStr + rightStr), isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
            }
        case .stringLiteral, .noSubstitutionTemplateLiteral:
            return EvaluationResult(value: .string(expr.text), isSyntacticallyString: true, resolvedOtherFiles: false, hasExternalReferences: false)
        case .templateExpression:
            return evaluateTemplateExpression(expr, location, evaluate)
        case .numericLiteral:
            return EvaluationResult(value: .number(Double(javaScript: expr.text)), isSyntacticallyString: false, resolvedOtherFiles: false, hasExternalReferences: false)
        case .identifier:
            return evaluateEntity(expr, location)
        case .elementAccessExpression, .propertyAccessExpression:
            if isEntityNameExpression(expr.expression) {
                return evaluateEntity(expr, location)
            }
        default:
            break
        }
        return EvaluationResult(value: .none, isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
    }
    return evaluate
}

func isTruthy(_ v: LiteralValue) -> Bool {
    switch v {
    case .string(let v):
        return !v.isEmpty
    case .number(let v):
        return v != 0 && !v.isNaN
    case .bool(let v):
        return v
    case let v as BigIntText:
        return v != BigIntText()
    default:
        break
    }
    fatalError("Unhandled case in IsTruthy")
}

func newResult(_ value: LiteralValue, _ isSyntacticallyString: Bool, _ resolvedOtherFiles: Bool, _ hasExternalReferences: Bool) -> EvaluationResult {
    return EvaluationResult(value: value, isSyntacticallyString: isSyntacticallyString, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
}

func anyToString(_ v: LiteralValue) -> Text {
    switch v {
    case .string(let v):
        return v
    case .number(let v):
        return Text(number: v)
    case .bool(let v):
        return v ? Text("true") : Text("false")
    case let v as BigIntText:
        return v.text
    default:
        break
    }
    fatalError("Unhandled case in AnyToString")
}

func evaluateTemplateExpression(_ expr: Node, _ location: Node, _ evaluate: (Node, Node) -> EvaluationResult) -> EvaluationResult {
    var sb: Builder = .none
    sb.writeString(expr.asTemplateExpression.head.text)
    var resolvedOtherFiles = false
    var hasExternalReferences = false
    for span in expr.asTemplateExpression.templateSpans.nodes {
        let spanResult = evaluate(span.expression, location)
        if spanResult.value.isNone {
            return EvaluationResult(value: .none, isSyntacticallyString: true, resolvedOtherFiles: false, hasExternalReferences: false)
        }
        sb.writeString(anyToString(spanResult.value))
        sb.writeString(span.asTemplateSpan.literal.text)
        resolvedOtherFiles = resolvedOtherFiles || spanResult.resolvedOtherFiles
        hasExternalReferences = hasExternalReferences || spanResult.hasExternalReferences
    }
    return EvaluationResult(value: sb.string(), isSyntacticallyString: true, resolvedOtherFiles: resolvedOtherFiles, hasExternalReferences: hasExternalReferences)
}
