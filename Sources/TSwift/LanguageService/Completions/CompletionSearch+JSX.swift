/// Attributes and closing tags of JSX elements.
extension CompletionSearch {
    func collectJSXAttributes() -> Outcome {
        let element = elementAroundCursor
        guard element.exists else { return .notThisPlace }
        let attributes = element.attributes
        let expected = checker.contextualType(attributes, .none)
        guard expected.exists else { return .notThisPlace }
        let withoutOwnNames = checker.contextualType(attributes, .ignoreNodeInferences)
        addMissing(properties(expected, withoutOwnNames, for: attributes), existing: attributes.properties.nodes)
        group = .member
        allowsNewNames = false
        return .found
    }

    /// The opening tag whose attributes can be typed at the cursor.
    private var elementAroundCursor: Node {
        guard contextToken.exists, contextToken.parent.exists else { return .none }
        let parent = contextToken.parent
        switch contextToken.kind {
        case .greaterThanToken where isJsxOpeningLikeElement(parent):
            // Only a `>` that ends type arguments leaves room for attributes.
            let before = navigator.precedingToken(before: contextToken.pos)
            return parent.typeArguments.nodes.isEmpty || before.exists && before.kind == .slashToken ? .none : parent
        case .greaterThanToken, .lessThanSlashToken, .slashToken, .identifier, .propertyAccessExpression, .jsxNamespacedName,
             .jsxAttributes, .jsxAttribute, .jsxSpreadAttribute:
            if isJsxOpeningLikeElement(parent) { return parent }
            if parent.kind == .jsxNamespacedName, isJsxOpeningLikeElement(parent.parent) { return parent.parent }
            return parent.kind == .jsxAttribute ? parent.parent.parent : .none
        case .stringLiteral: return parent.kind == .jsxAttribute || parent.kind == .jsxSpreadAttribute ? parent.parent.parent : .none
        case .closeBraceToken:
            if parent.kind == .jsxSpreadAttribute { return parent.parent.parent }
            return parent.kind == .jsxExpression && parent.parent.kind == .jsxAttribute ? parent.parent.parent.parent : .none
        default: return .none
        }
    }

    /// The name of the element that a closing tag belongs to is the only thing that can come there.
    var closingTagList: CompletionList? {
        var closing = location
        while closing.exists, closing.kind != .jsxClosingElement {
            switch closing.kind {
            case .lessThanSlashToken, .greaterThanToken, .identifier, .propertyAccessExpression: closing = closing.parent
            default: return nil
            }
        }
        guard closing.exists else { return nil }
        let name = getTextOfNode(closing.parent.asJsxElement.openingElement.tagName).string
        let end = navigator.hasChild(closing, .greaterThanToken) ? "" : ">"
        let typed = closing.tagName
        let start = navigator.start(of: typed)
        return CompletionList(items: [CompletionItem(label: name + end, kind: .class)], word: start..<max(start, typed.end))
    }
}
