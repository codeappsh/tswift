/// A statement written as a whole, with places for what is different each time.
struct StatementForm {
    let label: String
    /// How it looks.
    let detail: String
    let text: String
    var isTypeScriptOnly = false
    /// Whether it declares something, and so can come after `export`.
    var isDeclaration = false

    static func all(semicolon: String) -> [StatementForm] {
        [
            StatementForm(label: "for", detail: "for (let i = 0; …)", text: "for (let ${1:i} = 0; ${1:i} < ${2:items}.length; ${1:i}++) {\n\t$0\n}"),
            StatementForm(label: "for of", detail: "for (const … of …)", text: "for (const ${1:item} of ${2:items}) {\n\t$0\n}"),
            StatementForm(label: "for in", detail: "for (const … in …)", text: "for (const ${1:key} in ${2:object}) {\n\t$0\n}"),
            StatementForm(label: "while", detail: "while (…) { }", text: "while (${1:condition}) {\n\t$0\n}"),
            StatementForm(label: "do", detail: "do { } while (…)", text: "do {\n\t$1\n} while (${2:condition})\(semicolon)$0"),
            StatementForm(label: "if", detail: "if (…) { }", text: "if (${1:condition}) {\n\t$0\n}"),
            StatementForm(label: "if else", detail: "if (…) { } else { }", text: "if (${1:condition}) {\n\t$2\n} else {\n\t$0\n}"),
            StatementForm(
                label: "switch", detail: "switch (…) { }",
                text: "switch (${1:value}) {\n\tcase ${2:option}:\n\t\t$3\n\t\tbreak\(semicolon)\n\tdefault:\n\t\t$0\n}"),
            StatementForm(label: "try", detail: "try { } catch { }", text: "try {\n\t$1\n} catch (${2:error}) {\n\t$0\n}"),
            StatementForm(label: "function", detail: "function name() { }", text: "function ${1:name}($2) {\n\t$0\n}", isDeclaration: true),
            StatementForm(label: "async function", detail: "async function name() { }", text: "async function ${1:name}($2) {\n\t$0\n}", isDeclaration: true),
            StatementForm(
                label: "arrow function", detail: "const name = () => { }", text: "const ${1:name} = ($2) => {\n\t$3\n}\(semicolon)$0", isDeclaration: true),
            StatementForm(label: "class", detail: "class Name { }", text: "class ${1:Name} {\n\t$0\n}", isDeclaration: true),
            StatementForm(label: "interface", detail: "interface Name { }", text: "interface ${1:Name} {\n\t$0\n}", isTypeScriptOnly: true, isDeclaration: true),
            StatementForm(label: "enum", detail: "enum Name { }", text: "enum ${1:Name} {\n\t$0\n}", isTypeScriptOnly: true, isDeclaration: true),
        ]
    }
}

extension CompletionSearch {
    /// Only where a statement starts that nothing is written of but its first word.
    var statementForms: [CompletionItem] {
        guard !isInComment, keywords == .all || keywords == .functionBody, !wordAtCursor.isEmpty, endsLine else { return [] }
        let isExported = contextToken.exists && isOnCursorLine(contextToken.end)
            && (contextToken.kind == .exportKeyword || contextToken.kind == .defaultKeyword && contextToken.parent.kind != .defaultClause)
        guard isExported || startsStatement else { return [] }
        return StatementForm.all(semicolon: navigator.usesSemicolons ? ";" : "").compactMap { form in
            if form.isTypeScriptOnly && isJavaScript || isExported && !form.isDeclaration { return nil }
            // `export default const` is not possible.
            if isExported, contextToken.kind == .defaultKeyword, form.text.hasPrefix("const") || form.text.hasPrefix("enum") { return nil }
            var item = CompletionItem(label: form.label, kind: .snippet, rank: .global)
            item.detail = form.detail
            item.snippet = form.text
            return item
        }
    }

    private var endsLine: Bool {
        let rest = file.source.string(wordAtCursor.upperBound, navigator.endOfLine(at: position))
        return rest.first { $0 != " " && $0 != "\t" && $0 != "\r" }.map { $0 == "}" } ?? true
    }

    private var startsStatement: Bool {
        var node = previousToken
        while node.exists, navigator.start(of: node) == wordAtCursor.lowerBound {
            if isStatement(node), node.kind != .block { return node.parent.kind != .labeledStatement }
            node = node.parent
        }
        return false
    }
}
