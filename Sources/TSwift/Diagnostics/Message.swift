/// One of the compiler's fixed messages.
struct Message: Sendable {
    enum Category: UInt8, Sendable { case warning, error, suggestion, message }

    let text: StaticString
    let code: Int32
    let category: Category
    let isElided: Bool
    let reportsUnnecessary: Bool
    let reportsDeprecated: Bool

    @inline(__always)
    init(code: Int32, category: Category, text: StaticString, isElided: Bool = false,
         reportsUnnecessary: Bool = false, reportsDeprecated: Bool = false) {
        self.text = text
        self.code = code
        self.category = category
        self.isElided = isElided
        self.reportsUnnecessary = reportsUnnecessary
        self.reportsDeprecated = reportsDeprecated
    }
}

extension Message: Hashable {
    /// Every message has a code of its own.
    static func == (a: Message, b: Message) -> Bool { a.code == b.code }
    func hash(into hasher: inout Hasher) { hasher.combine(code) }
}
