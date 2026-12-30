/// Types and imports in JSDoc comments, which are code of their own.
extension FileNavigator {
    /// The type or the `@import` that `pos` is in, if it is in one. Nothing for text and for names of tags.
    func codeInComment(at pos: Int) -> Node {
        for info in file.jsDocInfos {
            for comment in info.comments where comment.pos <= pos && pos < comment.end {
                let tag = comment.asJSDoc.tags.nodes.find { $0.pos <= pos && pos <= $0.end }
                if tag.exists { return code(in: tag, at: pos) }
            }
        }
        return .none
    }

    /// The name or string at `pos` in a JSDoc comment, also in `@link` and `@param`. Nothing for plain text.
    func wordInComment(at pos: Int) -> Node {
        for info in file.jsDocInfos {
            for comment in info.comments where comment.pos <= pos && pos < comment.end { return word(in: comment, at: pos) }
        }
        return .none
    }

    private func word(in node: Node, at pos: Int) -> Node {
        if node.isToken { return node }
        var found = Node.none
        node.forEachChild { child in
            if start(of: child) <= pos, pos <= child.end { found = word(in: child, at: pos) }
            return found.exists
        }
        return found
    }

    private func code(in node: Node, at pos: Int) -> Node {
        switch node.kind {
        case .jsDocTypeExpression: return isInBraces(node, pos) ? node : .none
        case .jsDocImportTag: return pos > node.asJSDocImportTag.tagName.end ? node : .none
        case .jsDocAugmentsTag, .jsDocImplementsTag: return code(in: node.asJSDocAugmentsTag.className, at: pos)
        // The class of such a tag. Other types are in braces, and those are found before this.
        case .typeReference: return start(of: node) <= pos && pos <= node.end ? node : .none
        case .jsDocText, .jsDocLink, .jsDocLinkCode, .jsDocLinkPlain: return .none
        default: break
        }
        var found = Node.none
        node.forEachChild { child in
            if child.pos <= pos, pos <= child.end { found = code(in: child, at: pos) }
            return found.exists
        }
        return found
    }

    /// Whether a place is behind the opening brace of a type, and before the closing one if there is one.
    private func isInBraces(_ type: Node, _ pos: Int) -> Bool {
        let isClosed = type.end > type.pos && source[type.end - 1] == UInt8(ascii: "}") && type.type.end < type.end
        return start(of: type) < pos && (isClosed ? pos < type.end : pos <= type.end)
    }
}
