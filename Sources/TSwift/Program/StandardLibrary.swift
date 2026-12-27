/// The files of the standard library.
enum StandardLibrary {
    /// What the `lib` option accepts. Files are loaded in this order.
    static let names = """
        es5 es6 es2015 es7 es2016 es2017 es2018 es2019 es2020 es2021 es2022 es2023 es2024 es2025 es2026 esnext dom
        dom.iterable dom.asynciterable webworker webworker.importscripts webworker.iterable webworker.asynciterable
        scripthost es2015.core es2015.collection es2015.generator es2015.iterable es2015.promise es2015.proxy
        es2015.reflect es2015.symbol es2015.symbol.wellknown es2016.array.include es2016.intl es2017.arraybuffer
        es2017.date es2017.object es2017.sharedmemory es2017.string es2017.intl es2017.typedarrays
        es2018.asyncgenerator es2018.asynciterable es2018.intl es2018.promise es2018.regexp es2019.array
        es2019.object es2019.string es2019.symbol es2019.intl es2020.bigint es2020.date es2020.promise
        es2020.sharedmemory es2020.string es2020.symbol.wellknown es2020.intl es2020.number es2021.promise
        es2021.string es2021.weakref es2021.intl es2022.array es2022.error es2022.intl es2022.object es2022.string
        es2022.regexp es2023.array es2023.collection es2023.intl es2024.arraybuffer es2024.collection es2024.object
        es2024.promise es2024.regexp es2024.sharedmemory es2024.string es2025.collection es2025.float16 es2025.intl
        es2025.iterator es2025.promise es2025.regexp es2026.array es2026.collection es2026.error es2026.iterator
        es2026.json es2026.math es2026.typedarrays esnext.asynciterable esnext.symbol esnext.bigint esnext.weakref
        esnext.object esnext.regexp esnext.string esnext.float16 esnext.array esnext.collection esnext.error
        esnext.typedarrays esnext.iterator esnext.promise esnext.date esnext.decorators esnext.disposable esnext.intl
        esnext.modulesource esnext.sharedmemory esnext.temporal decorators decorators.legacy
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// Names for what is in the file of another name.
    private static let aliases = [
        "es6": "es2015", "es7": "es2016", "esnext.asynciterable": "es2018.asynciterable",
        "esnext.symbol": "es2019.symbol", "esnext.bigint": "es2020.bigint", "esnext.weakref": "es2021.weakref",
        "esnext.object": "es2024.object", "esnext.regexp": "es2024.regexp", "esnext.string": "es2024.string",
        "esnext.float16": "es2025.float16", "esnext.array": "es2026.array", "esnext.collection": "es2026.collection",
        "esnext.error": "es2026.error", "esnext.typedarrays": "es2026.typedarrays",
    ]

    private static let files = Set(names.map(file(named:)))
    private static let priorities = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0 + 1) })

    private static func file(named name: String) -> String { "lib.\(aliases[name] ?? name).d.ts" }

    /// The file for a value of the `lib` option, which may also be the name of the file. Nil if there is none.
    static func fileName(for library: String) -> String? {
        let name = library.lowercased()
        if files.contains(name) { return name }
        return priorities[name] == nil ? nil : file(named: name)
    }

    /// The file with everything a program gets that does not say which libraries it wants.
    static func defaultFileName(for options: CompilerOptions) -> String {
        switch options.getEmitScriptTarget() {
        // The name from before there was a file with everything for each version.
        case .es2015: "lib.es6.d.ts"
        case .none, .es5, .json: "lib.d.ts"
        case let target: "lib.\(target.name).full.d.ts"
        }
    }

    /// The package that can take the place of a file: `@typescript/lib-dom/iterable` for `lib.dom.iterable.d.ts`.
    static func replacement(for fileName: String) -> String {
        let parts = fileName.split(separator: ".").dropFirst().prefix { $0 != "d" }
        let rest = parts.dropFirst().joined(separator: "-")
        return "@typescript/lib-\(parts.first ?? "")" + (rest.isEmpty ? "" : "/" + rest)
    }

    static func priority(of fileName: String) -> Int {
        if fileName == "lib.d.ts" || fileName == "lib.es6.d.ts" { return 0 }
        return priorities[String(fileName.dropFirst(4).dropLast(5))] ?? names.count + 2
    }
}
