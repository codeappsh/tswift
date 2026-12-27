/// Fields that some kinds of nodes keep in a place of their own.
extension Node {
    /// Members have either a `?` or a `!` after their name.
    var questionToken: Node {
        get {
            let kind = kind
            let slot = Self.questionTokenSlot(kind)
            if slot != 0 { return Node(raw: field(slot)) }
            let postfix = postfixToken
            return postfix.exists && postfix.kind == .questionToken ? postfix : .none
        }
        nonmutating set { setField(Self.questionTokenSlot(kind), newValue.raw) }
    }

    var type: Node {
        get {
            let kind = kind
            if kind == .jsDocParameterTag || kind == .jsDocPropertyTag { return typeExpression }
            return Node(raw: field(Self.typeSlot(kind)))
        }
        nonmutating set { setField(Self.typeSlot(kind), newValue.raw) }
    }

    var text: Text {
        get {
            let kind = kind
            let slot = Self.textSlot(kind)
            if slot != 0 { return Text(raw: field(slot)) }
            switch kind {
            case .metaProperty: return name.text
            case .jsxNamespacedName:
                let name = asJsxNamespacedName
                return Text("\(name.namespace.text.string):\(name.name.text.string)")
            default: return .none
            }
        }
        nonmutating set { setField(Self.textSlot(kind), newValue.raw) }
    }
}
