/// How tightly the parts of a type hold together, loosest first.
enum TypePrecedence: Int, Comparable {
    case conditional, jsDoc, function, union, intersection, typeOperator, postfix, nonArray

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init(of node: Node) {
        self = switch node.kind {
        case .conditionalType: .conditional
        case .jsDocOptionalType, .jsDocVariadicType: .jsDoc
        case .functionType, .constructorType: .function
        case .unionType: .union
        case .intersectionType: .intersection
        // `infer T extends U` takes everything that follows it.
        case .inferType:
            node.asInferTypeNode.typeParameter.asTypeParameterDeclaration.constraint.exists ? .function : .typeOperator
        // Not quite right, but it gives `(typeof C)[]`.
        case .typeOperator, .typeQuery: .typeOperator
        case .indexedAccessType, .arrayType, .optionalType: .postfix
        default: .nonArray
        }
    }
}
