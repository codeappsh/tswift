/// Finds what can be typed at a place in a file, the way Microsoft's language service does.
///
/// It looks at the tokens around the cursor to tell what is being typed, collects the symbols that fit, and
/// turns those into items. Must run inside of its checker.
final class CompletionSearch {
    let program: Program
    let checker: Checker
    let navigator: FileNavigator
    let file: SourceFileNode
    let position: Int

    // MARK: The place

    /// The token before the cursor, which may be the word that is being typed.
    var previousToken = Node.none
    /// The last token before that word. It decides what can come here.
    var contextToken = Node.none
    /// What the names have to be visible from.
    var location = Node.none
    /// What stands before the dot.
    var owner = Node.none
    var propertyAccess = Node.none
    var isAfterDot = false
    var isAfterQuestionDot = false
    /// Right after `<`.
    var isAfterOpenTag = false
    /// Right after `</`.
    var isAfterCloseTag = false
    var isJSXNameExpected = false
    /// Right after the `=` of an attribute, where expressions need braces.
    var isJSXValueExpected = false
    /// What is typed of that value so far.
    var startedJSXValue = Node.none
    /// What other modules export. Without it, only what is in the file already is suggested.
    let catalog: ExportCatalog?
    var importStatement: ImportStatement?
    var isTypeExpected = false
    /// Whether the cursor is in the code of a JSDoc comment, where JavaScript can have types.
    var isInComment = false

    // MARK: The results

    var group = CandidateGroup.none
    var candidates: [NameCandidate] = []
    var keywords = KeywordGroup.none
    var allowsNewNames = false
    var literals: [LiteralValue] = []
    var recommended = Symbol.none
    /// Whether names that need an import fit here too.
    var takesImports = false

    init(program: Program, checker: Checker, navigator: FileNavigator, position: Int, catalog: ExportCatalog? = nil) {
        self.catalog = catalog
        self.program = program
        self.checker = checker
        self.navigator = navigator
        self.position = position
        file = navigator.file.node.asSourceFile
    }

    func run() -> CompletionList? {
        let code = navigator.codeInComment(at: position)
        guard code.exists else { return search() }
        isInComment = true
        navigator.root = code
        defer { navigator.root = navigator.file.node }
        return search()
    }

    private func search() -> CompletionList? {
        previousToken = navigator.precedingToken(before: position)
        if navigator.isInString(position, after: previousToken) { return stringList() }
        if previousToken.exists, let labels = labelList() { return labels }
        if !isInComment, let comment = navigator.comment(at: position) { return tagList(in: comment.range) }
        contextToken = previousToken
        if isTypingName { contextToken = navigator.precedingToken(before: previousToken.pos) }
        location = navigator.nameTouching(position)
        owner = navigator.token(at: position)
        guard readPlace() else { return keywords == .none ? nil : keywordList() }
        guard collect() else { return keywords == .none ? nil : keywordList() }
        findExpectedValues()
        return list()
    }

    private var isTypingName: Bool {
        previousToken.exists && position <= previousToken.end && (previousToken.isWord || previousToken.kind.isKeyword)
    }

    /// Collects the symbols that fit. False if there is nothing to suggest but keywords.
    private func collect() -> Bool {
        if isAfterDot || isAfterQuestionDot {
            collectMembers()
        } else if isAfterOpenTag {
            for tag in checker.getJsxIntrinsicTagNamesAt(location) { add(tag, tag.isDeclared(in: file) ? .normal : .global) }
            _ = collectByPlace()
            group = .global
            keywords = .none
        } else if isAfterCloseTag {
            let tag = checker.getSymbolAtLocation(contextToken.parent.parent.asJsxElement.openingElement.tagName, true)
            if tag.exists { add(tag) }
            group = .global
            keywords = .none
        } else {
            return collectByPlace()
        }
        return true
    }

    /// What one way of collecting says about the place.
    enum Outcome { case found, nothingFits, notThisPlace }

    private func collectByPlace() -> Bool {
        let ways = [
            collectTypeLiteralMembers, collectObjectMembers, collectImportStatements, collectImportedNames,
            collectImportAttributes, collectExportedLocals, collectConstructorKeywords, collectClassMembers,
            collectJSXAttributes, collectNames,
        ]
        for way in ways {
            let outcome = way()
            if outcome != .notThisPlace { return outcome == .found }
        }
        return false
    }

    // MARK: Adding

    func add(_ symbol: Symbol, _ rank: CompletionItem.Rank = .normal, _ origin: NameCandidate.Origin = []) {
        candidates.append(NameCandidate(symbol: symbol, rank: rank, origin: origin))
    }

    func add(_ symbols: Slice<Symbol>) {
        for symbol in symbols { add(symbol) }
    }

    // MARK: About the file

    var isJavaScript: Bool { file.scriptKind.isJavaScript }
    /// Whether errors are shown in the file. Without them, suggestions are more generous.
    var isChecked: Bool { !isJavaScript || isCheckJSEnabledForFile(file, program.options) }

    /// Whether the cursor is in a node or at one of its ends.
    func isEditing(_ node: Node) -> Bool { navigator.start(of: node) <= position && position <= node.end }
    func isOnCursorLine(_ pos: Int) -> Bool { navigator.areOnSameLine(pos, position) }
}
