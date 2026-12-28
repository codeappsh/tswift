/// The token at, before or after a place.
extension FileNavigator {
    /// The token whose space or text `pos` is in. The innermost node around it if there is no such token.
    func token(at pos: Int) -> Node { token(at: pos, countsTrivia: true, endingThere: nil) }

    /// The name that `pos` is in or right after, or else the token it is in.
    func nameTouching(_ pos: Int) -> Node {
        token(at: pos, countsTrivia: false) { isPropertyNameLiteral($0) || $0.kind.isKeyword || $0.kind == .privateIdentifier }
    }

    private func token(at pos: Int, countsTrivia: Bool, endingThere isWanted: ((Node) -> Bool)?) -> Node {
        var current = file.node
        while true {
            var next = Node.none
            var left = current.pos
            var right = current.end
            for child in children(of: current) {
                if let isWanted, child.end == pos, child.kind != .endOfFile {
                    let last = precedingToken(before: pos, in: child)
                    if last.exists, last.end == pos, isWanted(last) { return last }
                }
                if child.end < pos || child.end == pos && child.kind != .endOfFile {
                    left = child.end
                    continue
                }
                if (countsTrivia ? child.pos : start(of: child)) <= pos { next = child } else { right = child.pos }
                break
            }
            if next.exists {
                current = next
                continue
            }
            return current.isToken ? current : scannedToken(at: pos, from: left, to: right, in: current, countsTrivia, isWanted) ?? current
        }
    }

    private func scannedToken(
        at pos: Int, from left: Int, to right: Int, in parent: Node, _ countsTrivia: Bool, _ isWanted: ((Node) -> Bool)?
    ) -> Node? {
        for token in tokens(from: left, to: right, in: parent) where token.end <= right {
            if (countsTrivia ? token.pos : start(of: token)) <= pos, pos < token.end { return token }
            if let isWanted, token.end == pos, isWanted(token) { return token }
        }
        return nil
    }

    // MARK: Before

    /// The last token that starts before `pos`.
    func precedingToken(before pos: Int) -> Node { precedingToken(before: pos, in: file.node) }

    func precedingToken(before pos: Int, in node: Node) -> Node {
        if node.isTokenWithText, node.kind != .endOfFile { return node }
        guard let next = children(of: node).first(where: { pos < $0.end }) else {
            return lastToken(in: node, until: node.end, before: pos >= node.end ? node.end : pos)
        }
        if start(of: next) < pos, isValid(next) { return precedingToken(before: pos, in: next) }
        return lastToken(in: node, until: next.pos, before: pos >= next.pos ? node.end : pos)
    }

    /// Whether a node has a token to stand on.
    private func isValid(_ node: Node) -> Bool {
        node.kind != .endOfFile && !node.isBlankJSXText && node.end != start(of: node)
    }

    /// The last token of what is in `node` until `end`, if it starts before `limit`.
    private func lastToken(in node: Node, until end: Int, before limit: Int, isOutermost: Bool = true) -> Node {
        if node.isTokenWithText { return node }
        let children = children(of: node)
        let inside = children.filter { $0.end <= end && start(of: $0) < limit }
        let lastValid = inside.lastIndex(where: isValid)

        // Tokens after the last node come first. Nodes without any text can be among them.
        var pos = lastValid.map { inside[$0].end } ?? node.pos
        var after: [Node] = []
        for empty in inside[(lastValid.map { $0 + 1 } ?? 0)...] {
            after += tokens(from: pos, to: min(empty.pos, limit), in: node)
            pos = empty.end
        }
        after += tokens(from: pos, to: min(end, limit), in: node)
        if let last = after.last(where: { !$0.isBlankJSXText && start(of: $0) < min(end, limit) }) { return last }

        if children.isEmpty { return isOutermost ? .none : node }
        guard let lastValid else { return .none }
        return lastToken(in: inside[lastValid], until: inside[lastValid].end, before: limit, isOutermost: false)
    }

    // MARK: After

    /// The token right after another one, inside of `parent`.
    func nextToken(after previous: Node, in parent: Node) -> Node {
        var node = parent
        while true {
            if node.isToken, node.pos == previous.end { return node }
            if let next = children(of: node).last(where: { $0.pos <= previous.end && $0.end > previous.end }) {
                node = next
                continue
            }
            return tokens(from: previous.end, to: min(previous.end + 1, node.end), in: node).first ?? .none
        }
    }
}
