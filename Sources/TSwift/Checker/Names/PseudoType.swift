/// What can be said about a type from the source alone, without checking.
///
/// Isolated declarations need this: it says how to write a type, and `NodeBuilderImpl` turns it into
/// nodes. Unlike checker types these are never simplified, and several may stand for the same type.
class PseudoType: @unchecked Sendable {
    let kind: PseudoTypeKind
    init(_ kind: PseudoTypeKind) { self.kind = kind }

    /// The type as the class that goes with its kind.
    fileprivate func cast<Specific: PseudoType>(_: Specific.Type = Specific.self) -> Specific {
        guard let specific = self as? Specific else { fatalError("\(kind) is not a \(Specific.self)") }
        return specific
    }
}

enum PseudoTypeKind {
    case direct, inferred, noResult, maybeConstLocation, union
    case undefined, null, any, string, number, bigInt, boolean, `false`, `true`
    case singleCallSignature, tuple, objectLiteral, stringLiteral, numericLiteral, bigIntLiteral
}

let pseudoTypeUndefined = PseudoType(.undefined)
let pseudoTypeNull = PseudoType(.null)
let pseudoTypeAny = PseudoType(.any)
let pseudoTypeString = PseudoType(.string)
let pseudoTypeNumber = PseudoType(.number)
let pseudoTypeBigInt = PseudoType(.bigInt)
let pseudoTypeBoolean = PseudoType(.boolean)
let pseudoTypeFalse = PseudoType(.false)
let pseudoTypeTrue = PseudoType(.true)

/// The type a type node refers to.
final class PseudoTypeDirect: PseudoType, @unchecked Sendable {
    let typeNode: Node
    init(_ typeNode: Node) { self.typeNode = typeNode; super.init(.direct) }
}

/// The type of an expression too complex to understand without checking. Mostly an error for isolated
/// declarations; `errorNodes` are the parts to blame.
final class PseudoTypeInferred: PseudoType, @unchecked Sendable {
    let expression: Node
    let errorNodes: Slice<Node>
    let isSignatureReturn: Bool
    init(_ expression: Node, _ isSignatureReturn: Bool, _ errorNodes: Slice<Node> = .none) {
        (self.expression, self.isSignatureReturn, self.errorNodes) = (expression, isSignatureReturn, errorNodes)
        super.init(.inferred)
    }
}

/// The type of a declaration, or what a signature returns, where that is too complex.
final class PseudoTypeNoResult: PseudoType, @unchecked Sendable {
    let declaration: Node
    init(_ declaration: Node) { self.declaration = declaration; super.init(.noResult) }
}

/// Two types, of which only checking can tell which one the location asks for.
final class PseudoTypeMaybeConstLocation: PseudoType, @unchecked Sendable {
    let node: Node
    let constType: PseudoType
    let regularType: PseudoType
    init(_ node: Node, _ constType: PseudoType, _ regularType: PseudoType) {
        (self.node, self.constType, self.regularType) = (node, constType, regularType)
        super.init(.maybeConstLocation)
    }
}

final class PseudoTypeUnion: PseudoType, @unchecked Sendable {
    let types: [PseudoType]
    init(_ types: [PseudoType]) { self.types = types; super.init(.union) }
}

/// An object type with one call signature, as arrow and function expressions have.
final class PseudoTypeSingleCallSignature: PseudoType, @unchecked Sendable {
    let signature: Node
    let parameters: [PseudoParameter]
    let typeParameters: Slice<Node>
    let returnType: PseudoType
    init(_ signature: Node, _ parameters: [PseudoParameter], _ typeParameters: Slice<Node>, _ returnType: PseudoType) {
        (self.signature, self.parameters) = (signature, parameters)
        (self.typeParameters, self.returnType) = (typeParameters, returnType)
        super.init(.singleCallSignature)
    }
}

/// The type of an `as const` array.
final class PseudoTypeTuple: PseudoType, @unchecked Sendable {
    let elements: [PseudoType]
    init(_ elements: [PseudoType]) { self.elements = elements; super.init(.tuple) }
}

final class PseudoTypeObjectLiteral: PseudoType, @unchecked Sendable {
    let elements: [PseudoObjectElement]
    init(_ elements: [PseudoObjectElement]) { self.elements = elements; super.init(.objectLiteral) }
}

final class PseudoTypeLiteral: PseudoType, @unchecked Sendable {
    let node: Node
    init(_ kind: PseudoTypeKind, _ node: Node) { self.node = node; super.init(kind) }
}

extension PseudoType {
    func asPseudoTypeDirect() -> PseudoTypeDirect { cast() }
    func asPseudoTypeInferred() -> PseudoTypeInferred { cast() }
    func asPseudoTypeNoResult() -> PseudoTypeNoResult { cast() }
    func asPseudoTypeMaybeConstLocation() -> PseudoTypeMaybeConstLocation { cast() }
    func asPseudoTypeUnion() -> PseudoTypeUnion { cast() }
    func asPseudoTypeSingleCallSignature() -> PseudoTypeSingleCallSignature { cast() }
    func asPseudoTypeTuple() -> PseudoTypeTuple { cast() }
    func asPseudoTypeObjectLiteral() -> PseudoTypeObjectLiteral { cast() }
    func asPseudoTypeLiteral() -> PseudoTypeLiteral { cast() }
}

final class PseudoParameter: @unchecked Sendable {
    let rest: Bool
    let name: Node
    let optional: Bool
    let type: PseudoType
    init(_ rest: Bool, _ name: Node, _ optional: Bool, _ type: PseudoType) {
        (self.rest, self.name, self.optional, self.type) = (rest, name, optional, type)
    }
}
