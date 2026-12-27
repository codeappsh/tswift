extension DeclarationTransformer {
    /// With `stripInternal`, whatever has a comment with `@internal` is left out.
    func shouldStripInternal(_ node: Node) -> Bool { state.stripInternal && node.exists && isInternal(node) }

    private func isInternal(_ node: Node) -> Bool {
        let declaration = context.mostOriginal(node)
        guard isParseTreeNode(declaration) else { return false }
        if declaration.kind == .parameter { return isInternalParameter(declaration) }
        return declaration.kind != .jsxText && Comments.leading(state.file.source, declaration.pos).contains(where: isInternal)
    }

    /// The last comment before a parameter counts, which can be on the line of the parameter before it.
    private func isInternalParameter(_ parameter: Node) -> Bool {
        let source = state.file.source
        let parameters = parameter.parent.parameters.nodes
        let index = parameters.index(of: parameter)
        let start = index > 0 ? parameters[index - 1].end + 1 : parameter.pos
        var comments = Comments.trailing(source, Trivia.skip(source, start, stopAtComments: true))
        if index > 0 { comments += Comments.leading(source, parameter.pos) }
        return comments.last.map(isInternal) ?? false
    }

    private func isInternal(_ comment: CommentRange) -> Bool {
        state.file.source.slice(comment.range.pos, comment.range.end).contains(Text("@internal"))
    }
}
