/// A way to make a name from another module available in a file. It holds nothing of the program, so it can wait until
/// somebody picks it.
struct ImportFix: Sendable {
    /// The best comes first.
    enum Kind: UInt8, Sendable {
        /// Writes `module.` in front of the name, as the module is in the file as a whole.
        case useNamespace
        /// Writes `import("module").` in front of the name, as scripts cannot import types.
        case qualifyType
        case addToExisting
        case addNew
        /// Drops the `type` of the import that brings the name in.
        case dropType
    }

    /// `import { a }`, `import a`, `import * as a`, `import a = require()`
    enum Form: UInt8, Sendable { case named, `default`, namespace, commonJS }

    /// Whether the import may say `type`.
    enum TypeUse: Sendable { case allowed, required, notAllowed }

    let kind: Kind
    /// What the name is in the file.
    var name: String
    /// What the import is from.
    var path: String
    var form = Form.named
    var typeUse = TypeUse.allowed
    /// Whether to write `const { a } = require("module")`.
    var usesRequire = false
    /// Which of the imports in the file to use.
    var importIndex = 0
    /// Under which name the module is there already.
    var namespace = ""
}
