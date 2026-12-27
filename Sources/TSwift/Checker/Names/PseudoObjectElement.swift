/// A member of an object literal, as a `PseudoTypeObjectLiteral` has it.
final class PseudoObjectElement: @unchecked Sendable {
    enum Kind { case method, propertyAssignment, setAccessor, getAccessor }

    let kind: Kind
    let name: Node
    let optional: Bool
    /// Of everything but a property.
    let signature: Node
    /// Of a method.
    let typeParameters: Slice<Node>
    let parameters: [PseudoParameter]
    /// What a method or getter returns, or a property holds.
    private let result: PseudoType?
    /// Of a property.
    let readonly: Bool

    init(
        _ kind: Kind, name: Node, optional: Bool, signature: Node = .none, typeParameters: Slice<Node> = .none,
        parameters: [PseudoParameter] = [], result: PseudoType? = nil, readonly: Bool = false
    ) {
        (self.kind, self.name, self.optional, self.signature) = (kind, name, optional, signature)
        (self.typeParameters, self.parameters, self.result, self.readonly) = (typeParameters, parameters, result, readonly)
    }

    var type: PseudoType { result! }
    var returnType: PseudoType { result! }
    /// Of a setter.
    var parameter: PseudoParameter { parameters[0] }
}
