struct CommentRange: Sendable {
    let range: TextRange
    let isMultiLine: Bool
    let hasTrailingNewLine: Bool
}

enum Comments {
    /// Comments before `pos` ends in code: those that belong to what follows.
    static func leading(_ source: SourceText, _ pos: Int) -> [CommentRange] { read(source, pos, trailing: false) }

    /// Comments on the same line: those that belong to what came before.
    static func trailing(_ source: SourceText, _ pos: Int) -> [CommentRange] { read(source, pos, trailing: true) }

    private static func read(_ source: SourceText, _ start: Int, trailing: Bool) -> [CommentRange] {
        var comments: [CommentRange] = []
        var pos = start
        // Leading comments start on the line after, except at the start of the file.
        var isCollecting = trailing || start == 0
        if start == 0, source.byte(0) == 0x23, source.byte(1) == 0x21 { pos = Trivia.skipShebang(source.start, source.count) }
        while pos < source.count {
            let byte = source.byte(pos)
            switch byte {
            case 0x0D, 0x0A:
                pos += byte == 0x0D && source.byte(pos + 1) == 0x0A ? 2 : 1
                if trailing { return comments }
                isCollecting = true
            case 0x09, 0x0B, 0x0C, 0x20:
                pos += 1
            case 0x2F:
                let next = source.byte(pos + 1)
                guard next == 0x2F || next == 0x2A else { return comments }
                let isMultiLine = next == 0x2A
                let end = isMultiLine ? Trivia.skipBlock(source.start, source.count, pos + 2)
                    : Trivia.skipLine(source.start, source.count, pos + 2)
                if isCollecting {
                    comments.append(CommentRange(range: TextRange(pos, end), isMultiLine: isMultiLine,
                                                 hasTrailingNewLine: isFollowedByLineBreak(source, end)))
                }
                pos = end
            default:
                guard byte >= 0x80, source.decoded(at: pos).char.isWhiteSpaceLike else { return comments }
                pos += source.decoded(at: pos).size
            }
        }
        return comments
    }

    private static func isFollowedByLineBreak(_ source: SourceText, _ start: Int) -> Bool {
        var pos = start
        while pos < source.count {
            let current = source.decoded(at: pos)
            if current.char.isLineBreak { return true }
            guard current.char.isWhiteSpaceSingleLine else { return false }
            pos += current.size
        }
        return false
    }

    /// The JSDoc comments that belong to a node.
    static func jsDoc(of node: Node, in source: SourceText) -> [TextRange] {
        let hasTrailing = switch node.kind {
        case .parameter, .typeParameter, .functionExpression, .arrowFunction, .parenthesizedExpression, .variableDeclaration,
             .exportSpecifier: true
        default: false
        }
        let comments = (hasTrailing ? trailing(source, node.pos) : []) + leading(source, node.pos)
        // `/**` starts one, but `/**/` is an empty comment.
        return comments.map(\.range).filter {
            $0.end <= node.end && $0.count >= 4 && source.byte($0.pos + 1) == 0x2A && source.byte($0.pos + 2) == 0x2A
                && source.byte($0.pos + 3) != 0x2F
        }
    }
}
