/// Code with places to fill in, in the way the language server protocol writes it: `${1:name}` is a place with a name in it,
/// `$2` an empty one, and `$0` is where the cursor goes last. A tab is one level of indentation.
struct SnippetText {
    private(set) var text = ""
    private var places = 0

    mutating func write(_ code: String) { text += Self.escaped(code) }

    mutating func addPlace(_ name: String = "") {
        places += 1
        text += name.isEmpty ? "$\(places)" : "${\(places):\(Self.escaped(name).replacing("}", with: "\\}"))}"
    }

    mutating func end() { text += "$0" }

    /// A dollar sign is fine in a name, but means something here.
    private static func escaped(_ code: String) -> String {
        code.replacing("\\", with: "\\\\").replacing("$", with: "\\$")
    }
}
