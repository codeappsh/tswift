/// The item of a single symbol.
extension CompletionSearch {
    struct DisplayName {
        let text: Text
        /// Whether the name can only be used in brackets or quotes.
        var needsBrackets = false
    }

    /// How a symbol is shown. Nothing if it cannot be typed here.
    func displayName(of candidate: NameCandidate) -> DisplayName? {
        let symbol = candidate.symbol
        let name = candidate.origin.contains(.computedName) ? checker.symbolToString(symbol) : symbolName(symbol)
        if name.isEmpty || isKnownSymbol(symbol) { return nil }
        let isQuoted = name[0] == UInt8(ascii: "\"") || name[0] == UInt8(ascii: "'")
        if isQuoted, symbol.flags.has(.module) { return nil }
        if isIdentifierText(name, isJSXNameExpected ? .jsx : .standard) || symbol.isHashPrivate { return DisplayName(text: name) }
        if symbol.flags.has(.alias) { return DisplayName(text: name, needsBrackets: true) }
        switch group {
        case .member: return candidate.origin.contains(.computedName) ? DisplayName(text: name) : nil
        case .objectProperty: return DisplayName(text: quoted(name))
        case .propertyAccess, .global: return name[0] == UInt8(ascii: " ") ? nil : DisplayName(text: name, needsBrackets: true)
        case .none, .string: return DisplayName(text: name)
        }
    }

    func item(for candidate: NameCandidate, _ name: DisplayName) -> CompletionItem? {
        let symbol = candidate.symbol
        var item = CompletionItem(label: name.text.string, kind: kind(of: symbol), rank: candidate.rank)
        item.isDeprecated = isDeprecated(symbol)
        item.isRecommended = isRecommended(symbol)
        if group == .string {
            let escaped = name.text.escaped(quote: file.source[navigator.start(of: contextToken)])
            if escaped != name.text { item.insertText = escaped.string }
            return item
        }
        guard writeAccess(candidate, name, &item) else { return nil }
        writeImport(name.text, &item)
        if candidate.origin == .typeOnlyImport { item.fix = ImportFix(kind: .dropType, name: name.text.string, path: "") }
        if isJSXValueExpected {
            item.insertText = "{" + (item.insertText ?? item.label) + "}"
            if startedJSXValue.exists { item.replacement = navigator.start(of: startedJSXValue)..<startedJSXValue.end }
        }
        if item.filterText == nil { item.filterText = filterText(item) }
        return item
    }

    // MARK: Access

    /// Adds what has to be written around the name, such as `this.` or brackets. False if that is not possible.
    private func writeAccess(_ candidate: NameCandidate, _ name: DisplayName, _ item: inout CompletionItem) -> Bool {
        let origin = candidate.origin
        if origin.contains(.this) {
            item.insertText = name.needsBrackets ? "this[\(propertyKey(name.text))]" : "this.\(item.label)"
            return true
        }
        guard propertyAccess.exists else { return true }
        let isNullable = origin.contains(.nullable)
        if origin.contains(.bracketed) || name.needsBrackets || isNullable {
            var text = name.needsBrackets ? "[\(propertyKey(name.text))]" : origin.contains(.bracketed) ? "[\(item.label)]" : item.label
            if isNullable || propertyAccess.questionDotToken.exists { text = "?." + text }
            item.insertText = text
            let isTyped = name.text.hasPrefix(propertyAccess.name.text)
            item.replacement = navigator.start(of: contextToken)..<(isTyped ? propertyAccess.end : contextToken.end)
        }
        if origin.contains(.promise) { writeAwait(isNullable, name, &item) }
        return true
    }

    private func writeAwait(_ isNullable: Bool, _ name: DisplayName, _ item: inout CompletionItem) {
        let before = navigator.precedingToken(before: propertyAccess.pos)
        let needsSemicolon = before.exists && navigator.canEndStatement(at: before.end, before.parent)
        let awaited = (needsSemicolon ? ";" : "") + "(await " + getTextOfNode(propertyAccess.expression).string + ")"
        let member = item.insertText ?? item.label
        let hasDot = name.needsBrackets || member.hasPrefix("?.")
        item.insertText = awaited + (hasDot ? "" : isNullable ? "?." : ".") + member
        let isAwaited = propertyAccess.parent.kind == .awaitExpression
        item.replacement = navigator.start(of: isAwaited ? propertyAccess.parent : propertyAccess.expression)..<propertyAccess.end
    }

    private func propertyKey(_ name: Text) -> String {
        let isNumber = name[0] >= 0x30 && name[0] <= 0x39 && isNumericName(name)
        return (isNumber ? name : quoted(name)).string
    }

    // MARK: Imports

    /// Exports can have any string as their name, or that of a keyword. An import has to give those another name.
    private func writeImport(_ name: Text, _ item: inout CompletionItem) {
        let names = findAncestor(location) { $0.isNamedImportsOrExports }
        guard names.exists else { return }
        let isImport = names.kind == .namedImports
        if !isIdentifierText(name, .standard) {
            item.insertText = quoted(name).string
            let next = navigator.token(at: position)
            if isImport, next.isNone || next.keyword != .asKeyword { item.insertText! += " as " + name.asIdentifier }
        } else if isImport {
            let keyword = WellKnown.kind(of: name)
            if keyword == .awaitKeyword || keyword.isReservedInModules { item.insertText = "\(item.label) as \(item.label)_" }
        }
    }

    // MARK: Matching

    /// What the typed letters are compared with if that is neither the label nor the text to insert.
    private func filterText(_ item: CompletionItem) -> String? {
        let isHashTyped = wordStartsWithHash
        let inserted = item.insertText ?? ""
        if item.label.hasPrefix("#"), inserted.isEmpty || inserted.hasPrefix("this.#") {
            return isHashTyped ? nil : String(item.label.dropFirst())
        }
        if inserted.isEmpty || inserted.hasPrefix("this.") { return nil }
        let member = inserted.hasPrefix("?.") ? inserted.dropFirst(2) : inserted[...]
        if member.hasPrefix("[") { return typedDot + member.withoutBrackets }
        return inserted.hasPrefix("?.") ? typedDot + member : inserted
    }

    private var wordStartsWithHash: Bool { previousToken.exists && previousToken.kind == .privateIdentifier }
    private var typedDot: String { isAfterDot ? "." : isAfterQuestionDot ? "?." : "" }

    // MARK: About symbols

    private func isDeprecated(_ symbol: Symbol) -> Bool {
        let declarations = skipAlias(symbol, checker).declarationList
        return !declarations.isEmpty && declarations.every { checker.isDeprecatedDeclaration($0) }
    }

    private func isRecommended(_ symbol: Symbol) -> Bool {
        guard recommended.exists else { return false }
        return symbol == recommended || symbol.flags.has(.exportValue) && checker.getExportSymbolOfSymbol(symbol) == recommended
    }
}

extension Text {
    /// A name made of the letters of this text, for something that has no proper name.
    fileprivate var asIdentifier: String {
        var name = ""
        for scalar in string.unicodeScalars {
            let isAllowed = name.isEmpty ? Char(unicodeScalarLiteral: scalar).isIdentifierStart : Char(unicodeScalarLiteral: scalar).isIdentifierPart
            if isAllowed { name.unicodeScalars.append(scalar) } else if name.last != "_" { name += "_" }
        }
        let isUsable = !name.isEmpty && !WellKnown.kind(of: Text(name)).isReservedInModules
        return isUsable ? name : "_" + name
    }
}

extension Substring {
    /// `ab c` from `["ab c"]`.
    fileprivate var withoutBrackets: Substring {
        let inside = dropFirst().dropLast()
        guard let quote = inside.first, quote == "\"" || quote == "'" else { return inside }
        return inside.dropFirst().dropLast()
    }
}
