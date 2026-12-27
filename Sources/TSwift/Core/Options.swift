/// The JavaScript version being targeted. Raw values match tsc's.
enum ScriptTarget: Int32, Comparable, Sendable {
    case none = 0, es5, es2015, es2016, es2017, es2018, es2019, es2020, es2021, es2022, es2023, es2024, es2025, es2026
    case esnext = 99
    case json = 100

    static let latest = ScriptTarget.esnext
    static let latestStandard = ScriptTarget.es2026

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var name: String { self == .esnext ? "esnext" : "\(self)" }
}

enum LanguageVariant: UInt8, Sendable { case standard, jsx }

/// What a file holds, from its extension. Raw values match tsc's.
enum ScriptKind: Int32, Sendable {
    case unknown = 0, js, jsx, ts, tsx
    case json = 6

    var isJavaScript: Bool { self == .js || self == .jsx }
    var languageVariant: LanguageVariant { self == .ts || self == .unknown ? .standard : .jsx }
}
