/// Adds names to imports that are there already.
extension ImportEditor {
    mutating func add(_ fix: ImportFix, to existing: Node) {
        if existing.kind == .variableDeclaration {
            return add(fix.form == .default ? "default: \(fix.name)" : fix.name, toPattern: existing.name)
        }
        let clause = existing.importClause
        if fix.form == .default { return edits.insert(fix.name + ", ", at: navigator.start(of: clause)) }
        // A value cannot come in with `import type`, so all others get a `type` of their own.
        let losesType = clause.isTypeOnly && fix.typeUse == .notAllowed
        let isTypeOnly = (!clause.isTypeOnly || losesType) && fix.typeUse == .required
        add(SpecifierOrder.Name(text: fix.name, isTypeOnly: isTypeOnly), to: clause, asIfTypes: losesType)
        guard losesType else { return }
        removeType(after: clause.pos)
        for specifier in clause.specifiers { addType(to: specifier) }
    }

    private mutating func add(_ text: String, toPattern pattern: Node) {
        let elements = pattern.elements.nodes.map { $0 }
        if elements.isEmpty { return replace(pattern, with: "{ \(text) }") }
        insert(text, into: elements, at: elements.count, pattern)
    }

    /// - Parameter asIfTypes: Whether the names that are there will have a `type` in front of them.
    private mutating func add(_ name: SpecifierOrder.Name, to clause: Node, asIfTypes: Bool) {
        let text = (name.isTypeOnly ? "type " : "") + name.text
        let specifiers = clause.specifiers
        let bindings = clause.asImportClause.namedBindings
        if specifiers.isEmpty {
            if bindings.exists { replace(bindings, with: "{ \(text) }") } else { edits.insert(", { \(text) }", at: clause.name.end) }
            return
        }
        let (order, isSorted) = specifierOrder(in: clause)
        let names = specifiers.map { SpecifierOrder.Name(text: $0.name.text.string, isTypeOnly: asIfTypes || $0.isTypeOnly) }
        insert(text, into: specifiers, at: isSorted ? names.insertionIndex(of: name, order.compare) : specifiers.count, bindings)
    }

    /// The order in one import, or in all of them if that one has no names.
    private func specifierOrder(in clause: Node) -> (order: SpecifierOrder, isSorted: Bool) {
        if let found = SpecifierOrder.detect(in: [clause.specifierNames]) { return found }
        let all = statements.filter { $0.kind == .importDeclaration && $0.importClause.exists }
        return SpecifierOrder.detect(in: all.map(\.importClause.specifierNames)) ?? (SpecifierOrder(), true)
    }

    // MARK: Dropping `type`

    /// Lets a name that was imported as a type be used as a value.
    mutating func dropType(of name: String) {
        for specifier in file.imports {
            guard let node = specifier.importAround else { continue }
            if node.kind == .importEqualsDeclaration, node.isTypeOnly, node.name.text.string == name {
                return removeType(after: navigator.start(of: node) + "import".utf8.count)
            }
            guard node.kind == .importDeclaration, node.importClause.exists else { continue }
            let clause = node.importClause
            if let used = clause.specifiers.first(where: { $0.name.text.string == name }), clause.isTypeOnly || used.isTypeOnly {
                return clause.isTypeOnly ? dropType(of: clause, for: used) : dropType(ofSpecifier: used, in: clause)
            }
            let bindings = clause.asImportClause.namedBindings
            let whole = clause.name.exists ? clause.name : bindings.exists && bindings.kind == .namespaceImport ? bindings.name : .none
            if clause.isTypeOnly, whole.exists, whole.text.string == name { return dropType(of: clause, for: nil) }
        }
    }

    private mutating func dropType(ofSpecifier specifier: Node, in clause: Node) {
        let specifiers = clause.specifiers
        let index = specifiers.firstIndex(of: specifier)!
        let new = SpecifierOrder.Name(text: specifier.name.text.string, isTypeOnly: false)
        let place = clause.specifierNames.insertionIndex(of: new, specifierOrder(in: clause).order.compare)
        if place == index || place == index + 1 { return removeType(after: specifier.pos) }
        move(specifiers, from: index, to: place, in: clause)
    }

    private mutating func dropType(of clause: Node, for used: Node?) {
        removeType(after: clause.pos)
        let specifiers = clause.specifiers
        guard isVerbatim, specifiers.count > 1 else { return }
        // Types go last, so the only value goes first.
        if let used, used != specifiers[0], specifierOrder(in: clause).isSorted {
            move(specifiers, from: specifiers.firstIndex(of: used)!, to: 0, in: clause)
        }
        for specifier in specifiers where specifier != used { addType(to: specifier) }
    }

    private mutating func addType(to specifier: Node) {
        if !specifier.isTypeOnly { edits.insert("type ", at: navigator.start(of: specifier)) }
    }

    private mutating func removeType(after pos: Int) {
        let start = skipTrivia(source, pos)
        edits.remove(start..<skipTrivia(source, start + "type".utf8.count))
    }
}

// MARK: - Lists

extension ImportEditor {
    /// Moves a name within its braces, without its `type`.
    private mutating func move(_ specifiers: [Node], from index: Int, to place: Int, in clause: Node) {
        let moved = specifiers[index]
        let name = moved.propertyName.exists ? moved.propertyName : moved.name
        insert(source.string(navigator.start(of: name), moved.end), into: specifiers, at: place, clause.asImportClause.namedBindings)
        let isLast = index == specifiers.count - 1
        edits.remove(isLast ? specifiers[index - 1].end..<moved.end : navigator.start(of: moved)..<navigator.start(of: specifiers[index + 1]))
    }

    /// Puts an element into a list that is not empty, on a line of its own if the others have one.
    private mutating func insert(_ text: String, into elements: [Node], at index: Int, _ list: Node) {
        let starts = elements.map { navigator.start(of: $0) }
        if index < elements.count {
            let before = index == 0 ? navigator.start(of: list) : starts[index - 1]
            let isOnNewLine = !navigator.areOnSameLine(before, starts[index])
            return edits.insert(text + "," + (isOnNewLine ? lineBreak + navigator.indentation(at: starts[index]) : " "),
                                at: startWithComments(of: elements[index]))
        }
        let last = elements[index - 1]
        guard !navigator.areOnSameLine(navigator.start(of: list), list.end) else { return edits.insert(", " + text, at: last.end) }
        let end = Trivia.skip(source, last.end, stopAfterLineBreak: true)
        let endOfLine = end > last.end && source[end - 1].isLineBreak ? navigator.endOfLine(at: last.end) : last.end
        // The comma goes before a comment at the end of the line.
        edits.insert(",", at: last.end)
        edits.insert(lineBreak + navigator.indentation(at: starts[index - 1]) + text, at: endOfLine)
    }

    private mutating func replace(_ node: Node, with text: String) {
        edits.append(TextEdit(range: navigator.start(of: node)..<node.end, text: text))
    }
}

extension Node {
    /// The names between the braces of an import clause.
    fileprivate var specifiers: [Node] {
        let bindings = asImportClause.namedBindings
        return bindings.exists && bindings.kind == .namedImports ? bindings.elements.nodes.map { $0 } : []
    }

    fileprivate var specifierNames: [SpecifierOrder.Name] {
        specifiers.map { SpecifierOrder.Name(text: $0.name.text.string, isTypeOnly: $0.isTypeOnly) }
    }
}
