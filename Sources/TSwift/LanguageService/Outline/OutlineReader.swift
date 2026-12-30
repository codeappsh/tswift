/// Goes through the tree of a file and collects what it declares.
struct OutlineReader {
    private let source: SourceText
    private var offsets: OffsetReader
    private var containers: [String] = []
    private var functionDepth = 0
    private(set) var items: [OutlineItem] = []

    init(source: SourceText) {
        self.source = source
        offsets = OffsetReader(source)
    }

    mutating func read(_ node: Node) {
        // Made from a comment, so it isn't in the code.
        if node.flags.has(.reparsed) { return }
        let container = add(node)
        if let container { containers.append(container) }
        if node.isFunctionLike { functionDepth += 1 }
        node.forEachChild { read($0); return false }
        if node.isFunctionLike { functionDepth -= 1 }
        if container != nil { containers.removeLast() }
    }

    /// Returns its name when it was added and others can be in it.
    private mutating func add(_ node: Node) -> String? {
        guard let kind = kind(of: node), let range = nameRange(of: node) else { return nil }
        let name = range.isEmpty ? "default" : source.slice(range.lowerBound, range.upperBound).string
        let start = offsets.utf16(range.lowerBound)
        items.append(OutlineItem(name: name, kind: kind, range: start..<offsets.utf16(range.upperBound), containers: containers))
        return name
    }

    private func kind(of node: Node) -> CompletionItem.Kind? {
        switch node.kind {
        case .functionDeclaration: .function
        case .classDeclaration: .class
        case .interfaceDeclaration: .interface
        case .typeAliasDeclaration: .class
        case .enumDeclaration: .enum
        case .moduleDeclaration: .module
        case .methodDeclaration, .getAccessor, .setAccessor: .method
        case .constructor: .constructor
        case .variableDeclaration: kind(ofValue: node.initializer) ?? (isAtTop(node) ? .variable : nil)
        // The name of a variable is one of these when it takes an object or a list apart.
        case .bindingElement: isAtTop(node) ? .variable : nil
        case .propertyDeclaration, .propertyAssignment: kind(ofValue: node.initializer) == .function ? .method : nil
        default: nil
        }
    }

    private func kind(ofValue value: Node) -> CompletionItem.Kind? {
        guard value.exists else { return nil }
        if value.isFunctionExpressionOrArrow { return .function }
        return value.kind == .classExpression ? .class : nil
    }

    /// Variables in functions are only of use there.
    private func isAtTop(_ node: Node) -> Bool {
        functionDepth == 0 && (node.kind == .bindingElement || node.parent.parent.kind == .variableStatement)
    }

    /// Empty for a default export without a name. Nothing when parts of it have names instead.
    private func nameRange(of node: Node) -> Range<Int>? {
        if node.kind == .constructor { return keywordRange("constructor", of: node) }
        let name = node.name
        guard name.exists else {
            let start = skipTrivia(source, node.pos)
            return node.hasModifier(.default) ? start..<start : nil
        }
        guard !name.isBindingPattern, !name.isMissing else { return nil }
        return skipTrivia(source, name.pos)..<name.end
    }

    /// Behind modifiers such as `private`.
    private func keywordRange(_ keyword: String, of node: Node) -> Range<Int> {
        let start = skipTrivia(source, node.modifiers.isEmpty ? node.pos : node.modifiers.end)
        return start..<(start + keyword.utf8.count)
    }
}
