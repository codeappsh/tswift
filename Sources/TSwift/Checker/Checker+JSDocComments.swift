/// The JSDoc comments of nodes in JavaScript files. TypeScript files keep none yet.
extension Checker {
    func jsDocComments(of node: Node) -> Slice<Node> {
        guard node.exists, node.isInJavaScriptFile else { return .none }
        let file = node.sourceFile
        if let comments = jsDocCommentsByFile[file] { return comments[node] ?? .none }
        let comments = Dictionary(file.file.jsDocInfos.map { ($0.parent, Slice($0.comments)) }, uniquingKeysWith: { _, last in last })
        jsDocCommentsByFile[file] = comments
        return comments[node] ?? .none
    }
}

extension Node {
    var jsDocComments: Slice<Node> { Checker.current.jsDocComments(of: self) }
}
