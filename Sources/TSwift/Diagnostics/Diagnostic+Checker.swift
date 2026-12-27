/// Problems the checker reports, with the names it uses for building them up.
extension Diagnostic {
    convenience init(_ file: SourceFileNode, _ range: TextRange, _ message: Message, _ arguments: [LiteralValue]) {
        self.init(message, range, arguments.map(\.display))
        self.file = file
    }

    var code: Int32 { message.code }
    var loc: TextRange { range }
    var pos: Int { range.pos }
    var end: Int { range.end }
    var len: Int { range.count }
    var relatedInformation: [Diagnostic] { related }
    var messageChain: [Diagnostic] { chain }

    @discardableResult
    func addRelatedInfo(_ info: Diagnostic?) -> Diagnostic {
        if let info { related.append(info) }
        return self
    }
    @discardableResult
    func setRelatedInfo(_ infos: [Diagnostic]) -> Diagnostic {
        related = infos
        return self
    }
    @discardableResult
    func addMessageChain(_ item: Diagnostic?) -> Diagnostic {
        if let item { chain.append(item) }
        return self
    }
    func setCategory(_ category: Message.Category) { self.category = category }
    func setSkippedOnNoEmit() { isSkippedWithoutEmit = true }
}

func newDiagnostic(_ file: SourceFileNode, _ range: TextRange, _ message: Message!, _ arguments: [LiteralValue] = []) -> Diagnostic {
    Diagnostic(file, range, message, arguments)
}

/// A more general message that `chain` explains.
func newDiagnosticChain(_ chain: Diagnostic?, _ message: Message!, _ arguments: [LiteralValue] = []) -> Diagnostic {
    guard let chain else { return Diagnostic(.none, TextRange(0, 0), message, arguments) }
    return Diagnostic(chain.file, chain.range, message, arguments).addMessageChain(chain).setRelatedInfo(chain.related)
}

extension LiteralValue {
    static func number(_ value: Int) -> LiteralValue { .number(Double(value)) }

    /// How the value reads in a message.
    var display: String {
        switch self {
        case .none: ""
        case .string(let text): text.string
        case .number(let number): NumberText.string(number)
        case .bigInt(let value): (value.isNegative ? "-" : "") + value.digits.string
        case .bool(let value): value ? "true" : "false"
        }
    }
}
