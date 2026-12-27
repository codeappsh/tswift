/// A `tsconfig.json`, with what is needed to tell where in it something is wrong.
final class ConfigurationFile: @unchecked Sendable {
    struct Member {
        let name: String
        let nameNode: Node
        let value: Node
    }

    let source: SourceFile
    /// The files that this one builds on. Problems point into them, so they have to stay.
    var extended: [ConfigurationFile] = []
    var path: String { source.options.fileName }
    /// This file and all that it builds on.
    var allPaths: [String] { [path] + extended.flatMap(\.allPaths) }
    var folder: String { Path.directory(of: path) }

    init(_ text: SourceText, at path: String) {
        let cache = TextCache()
        defer { cache.deallocate() }
        source = SourceFile.parse(text, options: ParseOptions(fileName: path, jsxMakesModule: false, isAlwaysModule: false),
                                  scriptKind: .json, cache: cache)
        FileTable.add(source)
    }

    /// What the file consists of. Nothing if it is empty.
    var root: Node { source.statements.isEmpty ? .none : source.statements[0].asExpressionStatement.expression }

    /// The object, even if there are stray characters around it.
    var rootObject: Node {
        let root = root
        if root.exists, root.kind == .arrayLiteralExpression {
            return root.asArrayLiteralExpression.elements.first { $0.kind == .objectLiteralExpression } ?? root
        }
        return root
    }

    static func members(of object: Node) -> [Member] {
        guard object.exists, object.kind == .objectLiteralExpression else { return [] }
        return object.asObjectLiteralExpression.properties.compactMap { property in
            guard property.kind == .propertyAssignment, property.name.kind == .stringLiteral || property.name.kind == .identifier else { return nil }
            return Member(name: property.name.text.string, nameNode: property.name, value: property.asPropertyAssignment.initializer)
        }
    }

    /// The last one with a name counts.
    func member(_ name: String, of object: Node? = nil) -> Member? { Self.members(of: object ?? rootObject).last { $0.name == name } }

    /// An option, if this file sets it.
    func option(_ name: String) -> Member? { member("compilerOptions").flatMap { member(name, of: $0.value) } }

    /// The elements of a list, as they are in the tree.
    static func elements(of list: Node) -> [Node] {
        list.exists && list.kind == .arrayLiteralExpression ? list.asArrayLiteralExpression.elements.map(\.self) : []
    }

    static func value(of node: Node) -> JSONValue {
        switch node.kind {
        case .trueKeyword: .bool(true)
        case .falseKeyword: .bool(false)
        case .stringLiteral: .string(node.text.string)
        case .numericLiteral: .number(Double(node.text.string) ?? 0)
        case .prefixUnaryExpression: .number(-(Double(node.asPrefixUnaryExpression.operand.text.string) ?? 0))
        case .arrayLiteralExpression: .array(elements(of: node).map(value))
        case .objectLiteralExpression: .object(members(of: node).map { ($0.name, value(of: $0.value)) })
        default: .null
        }
    }

    /// A problem at a place in the file, or with the file as a whole.
    func diagnostic(_ message: Message, _ arguments: [String] = [], at node: Node = .none) -> Diagnostic {
        guard node.exists else { return Diagnostic(message, TextRange(0, 0), arguments) }
        let diagnostic = Diagnostic(message, TextRange(skipTrivia(source.source, node.pos), node.end), arguments)
        diagnostic.file = source.node.asSourceFile
        return diagnostic
    }
}
