/// Turns what was found into the list that an editor shows.
extension CompletionSearch {
    func list() -> CompletionList? {
        if file.scriptKind != .ts, let closing = closingTagList { return closing }
        removeUsedCases()
        if isChecked, !allowsNewNames, candidates.isEmpty, keywords == .none { return nil }
        var (items, names) = itemsForCandidates()
        for item in keywordItems where !names.contains(item.name) || showsAlways(item.kind) {
            names.insert(item.name)
            items.append(item.item)
        }
        if canHaveAssertion, !names.contains(Text("assert")) { items.append(CompletionItem(label: "assert", kind: .keyword, rank: .global)) }
        for literal in literals {
            items.append(item(for: literal))
            names.insert(name(of: literal))
        }
        if !isChecked { addPlainIdentifiers(to: &items, except: names) }
        if let missingCases { items.append(missingCases) }
        return CompletionList(items: items, word: wordAtCursor, allowsNewNames: allowsNewNames)
    }

    func keywordList() -> CompletionList {
        CompletionList(items: keywordItems.map(\.item), word: wordAtCursor, allowsNewNames: allowsNewNames)
    }

    /// Labels that a `break` or `continue` can go to.
    func labelList() -> CompletionList? {
        let statement = previousToken.kind == .breakKeyword || previousToken.kind == .continueKeyword || previousToken.kind == .identifier
            ? previousToken.parent : .none
        guard statement.exists, statement.kind == .breakStatement || statement.kind == .continueStatement else { return nil }
        var (items, node, seen) = ([CompletionItem](), statement, Set<Text>())
        while node.exists, !node.isFunctionLike {
            if node.kind == .labeledStatement, seen.insert(node.label.text).inserted {
                items.append(CompletionItem(label: node.label.text.string, kind: .property))
            }
            node = node.parent
        }
        return items.isEmpty ? nil : CompletionList(items: items, word: wordAtCursor)
    }

    private var wordAtCursor: Range<Int> {
        let word = previousToken
        guard word.exists, word.kind == .identifier || word.kind == .privateIdentifier || word.kind.isKeyword, !word.isMissing,
              position <= word.end else { return position..<position }
        return navigator.start(of: word)..<word.end
    }

    // MARK: Parts of the list

    private func itemsForCandidates() -> ([CompletionItem], Set<Text>) {
        let declaration = declarationAroundCursor
        var items: [CompletionItem] = []
        items.reserveCapacity(candidates.count + WellKnown.keywords.count)
        /// Names in the list, and whether they hide others of the same name.
        var seen: [Text: Bool] = [:]
        seen.reserveCapacity(candidates.count)
        for candidate in candidates {
            guard let name = displayName(of: candidate), seen[name.text] != true else { continue }
            if group == .global, !fits(candidate, declaring: declaration) { continue }
            if isJavaScript, !isTypeExpected, isOnlyType(candidate.symbol) { continue }
            guard let item = item(for: candidate, name) else { continue }
            items.append(item)
            let hides = candidate.origin.isEmpty || candidate.origin == .typeOnlyImport
            seen[name.text] = hides && (candidate.symbol.parent.exists || candidate.symbol.isDeclared(in: file))
        }
        return (items, Set(seen.keys))
    }

    private func isOnlyType(_ symbol: Symbol) -> Bool {
        let target = skipAlias(symbol, checker)
        let flags = target.combinedLocalAndExportSymbolFlags
        if flags.has(.value) { return false }
        return target.declarationList.isEmpty || !target.declarationList[0].isInJavaScriptFile || flags.has(.type)
    }

    private var keywordItems: [(name: Text, kind: Kind, item: CompletionItem)] {
        keywords.keywords(isJavaScript: isJavaScript).map {
            (WellKnown.text(of: $0.kind), $0.kind, CompletionItem(label: $0.name.description, kind: .keyword, rank: .global))
        }
    }

    /// Whether a keyword comes even if there is something else of that name.
    private func showsAlways(_ keyword: Kind) -> Bool { isTypeExpected ? keyword.isTypeKeyword : keyword.isAlsoCommonName }

    /// `import data from "./data.json" assert`
    private var canHaveAssertion: Bool {
        guard contextToken.exists, contextToken.kind == .stringLiteral else { return false }
        let parent = contextToken.parent
        return (parent.kind == .importDeclaration || parent.kind == .exportDeclaration) && parent.moduleSpecifier == contextToken
            && isOnCursorLine(contextToken.end)
    }

    /// Without types to go by, any name in the file may be the right one.
    private func addPlainIdentifiers(to items: inout [CompletionItem], except names: Set<Text>) {
        var seen = names
        func visit(_ node: Node) -> Bool {
            if node.kind == .identifier, !node.isMissing, navigator.start(of: node) != wordAtCursor.lowerBound,
               seen.insert(node.text).inserted {
                items.append(CompletionItem(label: node.text.string, kind: .text, rank: .plainIdentifier))
            }
            return node.forEachChild(visit)
        }
        file.node.forEachChild(visit)
    }

    // MARK: Literals

    private func item(for literal: LiteralValue) -> CompletionItem {
        let label = name(of: literal).string
        var item = CompletionItem(label: label, kind: .constant)
        if isJSXValueExpected {
            let needsNoBraces = literal.textIfAny.1 && literal.text.canBeAttribute(quote)
            if !needsNoBraces { item.insertText = "{" + label + "}" }
        }
        return item
    }

    private func name(of literal: LiteralValue) -> Text {
        switch literal {
        case .string(let text): quoted(text)
        case .number(let number): Text(number: number)
        case .bigInt(let number): number.text + Text("n")
        case .bool(let bool): Text(bool ? "true" : "false")
        case .none: .none
        }
    }

    /// The quotes that the file uses, going by its first import.
    private var quote: UInt8 {
        guard let first = navigator.file.imports.first(where: { $0.kind == .stringLiteral && !$0.flags.has(.reparsed) }) else {
            return UInt8(ascii: "\"")
        }
        return file.source[navigator.start(of: first)]
    }

    func quoted(_ text: Text) -> Text {
        let mark = Text(String(UnicodeScalar(quote)))
        return mark + text.escaped(quote: quote) + mark
    }
}
