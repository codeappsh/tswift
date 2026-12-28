/// The names that a file could import, for what has been typed so far.
struct ImportSuggestions {
    struct Suggestion {
        let fix: ImportFix
        let export: ModuleExport
        /// Lower is better.
        fileprivate let rank: UInt64
        /// The part of it by which one of several places is chosen.
        fileprivate var choice: UInt64 { rank >> 8 }
    }

    /// What is wanted at the place.
    struct Request {
        let typed: String
        var isTag = false
        var isType = false
        /// Whether a whole import statement is being written.
        var isStatement = false
    }

    /// The same thing under the same name. There is hardly ever more than one.
    fileprivate struct Group {
        let first: ModuleExport
        var others: [ModuleExport] = []
    }

    private let finder: ImportFixFinder
    private let request: Request
    /// Whether to write `node:fs` or `fs`, if the project has a habit.
    private let usesNodePrefix: Bool?

    init(_ finder: ImportFixFinder, _ request: Request) {
        (self.finder, self.request) = (finder, request)
        usesNodePrefix = Self.nodePrefix(in: finder.file, finder.program)
    }

    /// The best come first. `hidden` has the hashes of names that mean something else already.
    func find(in indexes: [ExportIndex], except hidden: Set<HashedKey>) -> [Suggestion] {
        var suggestions: [Suggestion] = []
        for group in groups(in: indexes, except: hidden) {
            let start = suggestions.count
            for export in [group.first] + group.others {
                for fix in finder.fixes(for: export, isTag: request.isTag, allowsType: request.isType) {
                    suggestions.append(Suggestion(fix: fix, export: export, rank: rank(fix, export)))
                }
            }
            guard suggestions.count > start + 1, let best = suggestions[start...].lazy.map(\.choice).min() else { continue }
            let chosen = suggestions[start...].filter { $0.choice == best }
            suggestions.replaceSubrange(start..., with: chosen)
        }
        // Moving numbers takes much less time than moving suggestions.
        let order = suggestions.enumerated().map { (rank: $1.rank, index: $0) }.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
        return order.map { suggestions[$0.index] }
    }

    private func groups(in indexes: [ExportIndex], except hidden: Set<HashedKey>) -> [Group] {
        var groups: [Group] = []
        var places: [HashedKey: Int] = [:]
        for index in indexes {
            index.search(request.typed) { export in
                guard canSuggest(export), !hidden.contains(HashedKey(export.nameHash)) else { return }
                if let place = places[HashedKey(export.groupHash)] { return groups[place].add(export) }
                places[HashedKey(export.groupHash)] = groups.count
                groups.append(Group(first: export))
            }
        }
        return groups
    }

    private func canSuggest(_ export: ModuleExport) -> Bool {
        if !export.isUnknown {
            let fits = request.isType ? export.flags.has(.type | .module) : request.isStatement || export.hasValue
            if !fits { return false }
        }
        guard export.isPlainName, export.id.module.isAmbient || export.id.module.name != finder.file.path else { return false }
        return !request.isTag || export.isRenameable || !isIntrinsicJsxName(Text(export.name))
    }

    /// From the most important to the least: how the name gets into the file, the habit with `node:`, whether importing it could
    /// lead back to this file, and how many folders the path goes through. What follows only puts them in order.
    private func rank(_ fix: ImportFix, _ export: ModuleExport) -> UInt64 {
        let isAgainstHabit = usesNodePrefix.map { fix.path.hasPrefix("node:") != $0 } ?? false
        let mayBeCircular = fix.kind == .addNew && export.isIndexOfOthers && Path.contains(Path.directory(of: export.moduleFile), finder.file.path)
        var rank = UInt64(fix.kind.rawValue)
        rank = rank << 1 | (isAgainstHabit ? 1 : 0)
        rank = rank << 1 | (mayBeCircular ? 1 : 0)
        rank = rank << 16 | UInt64(Path.partCount(fix.path))
        rank = rank << 1 | (fix.path.hasPrefix("./") ? 0 : 1)
        return rank << 7 | UInt64(fix.form.rawValue)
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

extension ImportSuggestions.Group {
    /// The same export can be found in several files.
    fileprivate mutating func add(_ export: ModuleExport) {
        if first.id == export.id {
            self = Self(first: export.merged(with: first), others: others)
        } else if let index = others.firstIndex(where: { $0.id == export.id }) {
            others[index] = export.merged(with: others[index])
        } else {
            others.append(export)
        }
    }
}

extension ModuleExport {
    /// Whether an `index` file passes it on.
    fileprivate var isIndexOfOthers: Bool {
        isReexport && ["index.js", "index.jsx", "index.d.ts", "index.ts", "index.tsx"].contains(Path.fileName(of: moduleFile))
    }
}

/// A key that is a hash already, so collections need no other.
struct HashedKey: Hashable {
    let hash: UInt64
    init(_ hash: UInt64) { self.hash = hash }
    func hash(into hasher: inout Hasher) { hasher.combine(hash) }
    func _rawHashValue(seed: Int) -> Int { Int(truncatingIfNeeded: hash) ^ seed }
}
