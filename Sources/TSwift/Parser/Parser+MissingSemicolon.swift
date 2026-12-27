extension Parser {
    /// Explains a missing semicolon after an expression as helpfully as possible: the expression is
    /// often a misspelled keyword or a keyword in the wrong place.
    @inline(never)
    mutating func reportMissingSemicolon(after node: Node) {
        // module `M1` { } parses as a tagged template.
        if node.kind == .taggedTemplateExpression {
            error(.module_declaration_names_may_only_use_or_quoted_strings,
                  at: skipTrivia(node.asTaggedTemplateExpression.template.range))
            return
        }
        let name = node.kind == .identifier ? node.asIdentifier.text.string : ""
        if name.isEmpty {
            errorExpected(.semicolonToken)
            return
        }
        let pos = Trivia.skip(source, node.pos)
        switch name {
        case "const", "let", "var":
            error(.variable_declaration_not_allowed_at_this_location, from: pos, to: node.end)
        case "declare":
            break // What follows has already been reported.
        case "interface":
            reportInvalidName(.interface_name_cannot_be_0, .interface_must_be_given_a_name, .openBraceToken)
        case "is":
            error(.a_type_predicate_is_only_allowed_in_return_type_position_for_functions_and_methods,
                  from: pos, to: scanner.tokenStart)
        case "module", "namespace":
            reportInvalidName(.namespace_name_cannot_be_0, .namespace_must_be_given_a_name, .openBraceToken)
        case "type":
            reportInvalidName(.type_alias_name_cannot_be_0, .type_alias_must_be_given_a_name, .equalsToken)
        default:
            reportUnknownWord(name, TextRange(pos, node.end))
        }
    }

    private mutating func reportUnknownWord(_ name: String, _ range: TextRange) {
        let keywords = WellKnown.keywords.map(\.0.description).filter { $0.utf8.count > 2 }
        if let suggestion = spellingSuggestion(for: name, among: keywords) ?? missingSpaceSuggestion(name, keywords) {
            error(.unknown_keyword_or_identifier_Did_you_mean_0, at: range, suggestion)
        } else if token != .unknown {
            error(.unexpected_keyword_or_identifier, at: range)
        }
    }

    private func missingSpaceSuggestion(_ name: String, _ keywords: [String]) -> String? {
        keywords.first { name.utf8.count > $0.utf8.count + 2 && name.hasPrefix($0) }
            .map { "\($0) \(name.dropFirst($0.count))" }
    }

    private mutating func reportInvalidName(_ message: Message, _ blankMessage: Message, _ tokenIfBlank: Kind) {
        if token == tokenIfBlank { error(blankMessage) } else { error(message, scanner.tokenValue().string) }
    }

    func skipTrivia(_ range: TextRange) -> TextRange { TextRange(Trivia.skip(source, range.pos), range.end) }
}
