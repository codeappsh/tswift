import Darwin

/// The JSDoc comments of nodes. In TypeScript files, only those with a link are there yet.
extension Checker {
    func jsDocComments(of node: Node) -> Slice<Node> {
        guard node.exists, node.flags.has(.hasJSDoc) else { return .none }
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

extension Node {
    /// Whether a comment before the node starts a line with `@deprecated`. Looks at the text, since most comments of
    /// TypeScript files are never parsed.
    var hasDeprecatedTag: Bool {
        let source = sourceFile.file.source
        return Comments.jsDoc(of: self, in: source).contains { Self.hasDeprecatedTag(source.bytes[$0.pos + 3..<$0.end - 2]) }
    }

    private static func hasDeprecatedTag(_ comment: Swift.Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        let tag: StaticString = "@deprecated"
        var isStart = true
        for (index, byte) in zip(comment.indices, comment) {
            if byte == UInt8(ascii: "@"), isStart, comment.endIndex - index >= tag.utf8CodeUnitCount,
               memcmp(comment.base.baseAddress! + index, tag.utf8Start, tag.utf8CodeUnitCount) == 0 {
                let end = index + tag.utf8CodeUnitCount
                if end == comment.endIndex || !isIdentifierPart(comment[end]) { return true }
            }
            switch byte {
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"): isStart = true
            case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "*"): break
            default: isStart = false
            }
        }
        return false
    }

    private static func isIdentifierPart(_ byte: UInt8) -> Bool { Char(Int32(byte)).isIdentifierPart }
}
