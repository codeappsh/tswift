/// Something that can be typed at a place in a file.
public struct CompletionItem: Sendable {
    /// What an icon shows. The numbers are those of the language server protocol.
    public enum Kind: UInt8, Sendable {
        case text = 1, method, function, constructor, field, variable, `class`, interface, module, property, unit, value,
             `enum`, keyword, snippet, color, file, reference, folder, enumMember, constant
    }

    /// How early an item comes in the list.
    public enum Rank: UInt8, Sendable {
        case local = 10, normal, optionalMember, spreadMember, classMember, global, autoImport, snippet, plainIdentifier
    }

    public var label: String
    public var kind: Kind
    public var rank = Rank.normal
    /// Deprecated names come after all others.
    public var isDeprecated = false
    /// Whether the list should start with this one selected.
    public var isRecommended = false
    /// What to put into the file, if not the label.
    public var insertText: String?
    /// What to compare with the typed letters, if not the label.
    public var filterText: String?
    /// The bytes of the file to replace, if not just the word at the cursor.
    public var replacement: Range<Int>?
    /// Where the name is imported from, if it is not in the file yet.
    public var importPath: String?
    /// What sets the item apart from others that are called the same.
    public var detail: String?
    /// Code with places to fill in, to put into the file instead. It is written as in the language server protocol, with
    /// `${1:name}` for a place, `$0` for where the cursor goes last, and tabs for levels of indentation.
    public var snippet: String?
    /// Whether picking the item takes more changes than putting it in: see `ProjectSession.edits(for:in:)`.
    public var needsEdits: Bool { fix != nil }
    var fix: ImportFix?

    /// Sorting by this and then by label gives the order that other editors show.
    public var sortText: String { (isDeprecated ? "z" : "") + String(rank.rawValue) }
}

/// What can be typed at a place in a file.
public struct CompletionList: Sendable {
    public var items: [CompletionItem]
    /// The bytes of the word at the cursor, which an item replaces unless it says otherwise. Empty if there is none.
    public var word: Range<Int>
    /// Whether something new can be typed here just as well, so that a comma or dot should not pick an item.
    public var allowsNewNames = false
    /// False while other files and packages are still being read, so that names from there are missing. Ask again later.
    public var isComplete = true
}
