/// Something that a module offers to others. It holds no part of the program it was found in, so it can outlive it.
final class ModuleExport: Sendable {
    /// A file, by its path without links, or what `declare module "name"` declares.
    struct Module: Hashable, Sendable {
        let name: String
        var isAmbient = false
    }

    struct ID: Hashable, Sendable {
        let module: Module
        let name: String
    }

    /// How it is exported. The order matters where the same thing is found twice: the first one counts.
    enum Syntax: UInt8, Sendable {
        /// `export const x`
        case modifier
        /// `export { x }`
        case named
        /// `export default function f() {}`
        case defaultModifier
        /// `export default f`
        case defaultDeclaration
        /// `export = x`, and the members of `x`
        case equals
        /// `export * from "module"`
        case star
        /// `module.exports = {}`
        case moduleExports
        /// `exports.x = {}`
        case exportsProperty
    }

    let id: ID
    /// What to call it in the importing file.
    let name: String
    /// The file of the module. Empty if the module is ambient.
    let moduleKey: PathKey
    /// The file that it was found in.
    let fileKey: PathKey
    /// The name of the package that it was found in. Empty for the project's own files.
    let package: String
    let syntax: Syntax
    let flags: SymbolFlags
    let kind: CompletionItem.Kind
    /// Whether it is exported as a type, whatever it is.
    let isTypeOnly: Bool
    /// What it stands for, if it comes from somewhere else.
    let target: ID?
    /// Whether the module is named by a relative path that leads to nothing.
    let isUnresolved: Bool

    // Worked out once, as every key that is typed goes through tens of thousands of exports.

    /// Stands for the name.
    let nameHash: UInt64
    /// Is the same for the same thing under the same name, from places between which the better one is chosen.
    let groupHash: UInt64
    /// Whether the name can be written in code as it is.
    let isPlainName: Bool

    init(id: ID, name: String, moduleFile: String, file: String, package: String, syntax: Syntax, flags: SymbolFlags,
         kind: CompletionItem.Kind, isTypeOnly: Bool, target: ID?, isUnresolved: Bool) {
        (self.id, self.name, self.package) = (id, name, package)
        (moduleKey, fileKey) = (PathKey(moduleFile), PathKey(file))
        (self.syntax, self.flags, self.kind, self.isTypeOnly) = (syntax, flags, kind, isTypeOnly)
        (self.target, self.isUnresolved) = (target, isUnresolved)
        nameHash = PathKey.hash(name)
        groupHash = Self.groupHash(target ?? id, nameHash, origin: id.module.isAmbient ? id.module.name : package, file)
        isPlainName = isIdentifierText(Text(name), .standard) && !Text(name).isReservedWord
    }

    private static func groupHash(_ target: ID, _ nameHash: UInt64, origin: String, _ file: String) -> UInt64 {
        // Lets the preference for one of `fs` and `node:fs` decide.
        let isNode = NodeCoreModules.names.contains(origin) && Path.has(file, "/node_modules/@types/node/")
        let parts = [PathKey.hash(target.module.name), target.module.isAmbient ? 1 : 0, PathKey.hash(target.name),
                     PathKey.hash(isNode ? "node:" + origin : origin)]
        return parts.reduce(nameHash) { TextHash.mix($0 ^ $1, 0xe703_7ed1_a0b4_28db) &+ $1 }
    }

    var moduleFile: String { moduleKey.path }
    var file: String { fileKey.path }

    /// Whether the importing file is free to choose the name.
    var isRenameable: Bool { id.name == "default" || id.name == "export=" }
    /// Whether nobody knows what it stands for.
    var isUnknown: Bool { flags == .alias }
    var hasValue: Bool { flags.has(.value) }
    var isReexport: Bool { target?.module != id.module }
    /// Whether it can change when only other files do.
    var dependsOnOthers: Bool { isUnknown || syntax == .star || isUnresolved || target.map { $0.module != id.module } ?? false }

    func isSame(as other: ModuleExport) -> Bool {
        id == other.id && name == other.name && flags == other.flags && target == other.target && syntax == other.syntax
            && kind == other.kind && isTypeOnly == other.isTypeOnly && isUnresolved == other.isUnresolved
    }

    /// The same export as `other`, which was found in another place, with what is known of both.
    func merged(with other: ModuleExport) -> ModuleExport {
        // What a module declares itself says more than what others add to it.
        let file = [file, other.file].min { ($0 == moduleFile ? 0 : 1, $0) < ($1 == moduleFile ? 0 : 1, $1) }!
        return ModuleExport(id: id, name: name, moduleFile: moduleFile, file: file, package: package,
                     syntax: syntax.rawValue < other.syntax.rawValue ? syntax : other.syntax, flags: flags | other.flags,
                     kind: kind.rawValue < other.kind.rawValue ? kind : other.kind, isTypeOnly: isTypeOnly || other.isTypeOnly,
                     target: target, isUnresolved: isUnresolved)
    }
}
