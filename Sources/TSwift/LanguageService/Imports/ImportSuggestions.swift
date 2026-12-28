/// The names that a file could import, for what has been typed so far.
struct ImportSuggestions {
    struct Suggestion {
        let fix: ImportFix
        let export: ModuleExport
        /// How many folders the path goes through.
        fileprivate let depth: Int
        /// Whether importing it could lead back to this file.
        fileprivate let mayBeCircular: Bool
    }

    /// What is wanted at the place.
    struct Request {
        let typed: String
        var isTag = false
        var isType = false
        /// Whether a whole import statement is being written.
        var isStatement = false
    }

    /// The same thing under the same name, from places between which the better one is chosen.
    private struct Group: Hashable {
        let target: ModuleExport.ID
        let name: String
        let origin: String
    }

    private let finder: ImportFixFinder
    private let request: Request
    /// Whether to write `node:fs` or `fs`, if the project has a habit.
    private let usesNodePrefix: Bool?

    init(_ finder: ImportFixFinder, _ request: Request) {
        (self.finder, self.request) = (finder, request)
        usesNodePrefix = Self.nodePrefix(in: finder.file, finder.program)
    }

    /// - Parameter isHidden: Whether there is something else under that name already.
    func find(in indexes: [ExportIndex], except isHidden: (String) -> Bool) -> [Suggestion] {
        var groups: [Group: [ModuleExport]] = [:]
        for index in indexes {
            index.search(request.typed) { export in
                if canSuggest(export), !isHidden(export.name) { add(export, to: &groups) }
            }
        }
        var suggestions: [Suggestion] = []
        for exports in groups.values {
            let found = exports.flatMap { export in
                finder.fixes(for: export, isTag: request.isTag, allowsType: request.isType).map { suggestion($0, export) }
            }
            guard let best = found.min(by: { rank($0, before: $1) < 0 }) else { continue }
            suggestions += found.filter { rank($0, before: best) == 0 }
        }
        return suggestions.sorted(by: isBefore)
    }

    private func canSuggest(_ export: ModuleExport) -> Bool {
        if !export.isUnknown {
            let fits = request.isType ? export.flags.has(.type | .module) : request.isStatement || export.hasValue
            if !fits { return false }
        }
        let name = Text(export.name)
        if !export.id.module.isAmbient, export.id.module.name == finder.file.path { return false }
        if request.isTag, !export.isRenameable, isIntrinsicJsxName(name) { return false }
        return isIdentifierText(name, .standard) && !name.isReservedWord
    }

    private func add(_ export: ModuleExport, to groups: inout [Group: [ModuleExport]]) {
        var origin = export.id.module.isAmbient ? export.id.module.name : export.package
        // Lets the preference for one of `fs` and `node:fs` decide.
        if NodeCoreModules.names.contains(origin), export.file.contains("/node_modules/@types/node/") { origin = "node:" + origin }
        let group = Group(target: export.target ?? export.id, name: export.name, origin: origin)
        if let index = groups[group]?.firstIndex(where: { $0.id == export.id }) {
            groups[group]![index] = export.merged(with: groups[group]![index])
        } else {
            groups[group, default: []].append(export)
        }
    }

    private func suggestion(_ fix: ImportFix, _ export: ModuleExport) -> Suggestion {
        let isIndex = export.isReexport && ["index.js", "index.jsx", "index.d.ts", "index.ts", "index.tsx"].contains(Path.fileName(of: export.moduleFile))
        return Suggestion(fix: fix, export: export, depth: Path.partCount(fix.path),
                          mayBeCircular: fix.kind == .addNew && isIndex && Path.contains(Path.directory(of: export.moduleFile), finder.file.path))
    }

    // MARK: The order

    /// Below zero if `a` is better, zero if both are as good.
    private func rank(_ a: Suggestion, before b: Suggestion) -> Int {
        if a.fix.kind != b.fix.kind { return Int(a.fix.kind.rawValue) - Int(b.fix.kind.rawValue) }
        if let usesNodePrefix {
            let (first, second) = (a.fix.path.hasPrefix("node:"), b.fix.path.hasPrefix("node:"))
            if first != second { return first == usesNodePrefix ? -1 : 1 }
        }
        if a.mayBeCircular != b.mayBeCircular { return a.mayBeCircular ? 1 : -1 }
        return a.depth - b.depth
    }

    private func isBefore(_ a: Suggestion, _ b: Suggestion) -> Bool {
        let rank = rank(a, before: b)
        if rank != 0 { return rank < 0 }
        let (first, second) = (a.fix.path.hasPrefix("./"), b.fix.path.hasPrefix("./"))
        if first != second { return first }
        if a.fix.path != b.fix.path { return a.fix.path.utf8.lexicographicallyPrecedes(b.fix.path.utf8) }
        return a.fix.form.rawValue < b.fix.form.rawValue
    }

    private static func nodePrefix(in file: ProgramFile, _ program: Program) -> Bool? {
        for name in file.source.imports.map(\.text.string) {
            if NodeCoreModules.names.contains(name) { return false }
            if name.hasPrefix("node:"), !NodeCoreModules.isOnlyPrefixed(name) { return true }
        }
        for file in program.files { if let answer = file.source.usesNodePrefix { return answer } }
        return nil
    }
}
