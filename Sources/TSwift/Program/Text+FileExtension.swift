/// The extensions of the files that TypeScript knows.
enum FileExtension {
    static let ts = Text(".ts"), tsx = Text(".tsx"), dts = Text(".d.ts")
    static let mts = Text(".mts"), dmts = Text(".d.mts"), cts = Text(".cts"), dcts = Text(".d.cts")
    static let js = Text(".js"), jsx = Text(".jsx"), mjs = Text(".mjs"), cjs = Text(".cjs")
    static let json = Text(".json")

    static let typeScript = [ts, tsx, dts, cts, dcts, mts, dmts]
    static let javaScript = [js, jsx, mjs, cjs]
    /// Node wants to see these in every import.
    static let neverOptional = [mts, dmts, mjs, cts, dcts, cjs]
    /// Declaration files come first, as their extensions end like the others.
    static let typeScriptLongestFirst = [dts, dcts, dmts, ts, tsx, mts, cts]
    static let known = [dts, dmts, dcts, mjs, mts, cjs, cts, ts, js, tsx, jsx, json]

    static func isTypeScript(_ text: Text) -> Bool { typeScript.contains(text) }
}

extension Text {
    func hasExtension(_ fileExtension: Text) -> Bool { count > fileExtension.count && hasSuffix(fileExtension) }
    func hasExtension(among extensions: [Text]) -> Bool { extensions.contains { hasExtension($0) } }

    /// The extension at the end of a path if TypeScript knows it.
    var knownExtension: Text { FileExtension.known.first { hasExtension($0) } ?? .none }

    /// The extension if it is one of TypeScript, as opposed to JavaScript.
    var typeScriptExtension: Text { FileExtension.typeScriptLongestFirst.first { hasExtension($0) } ?? .none }

    /// `.d.ts`, or something like `.d.css.ts`.
    var declarationFileExtension: Text {
        let name = lastPathPart
        if let match = [FileExtension.dts, FileExtension.dcts, FileExtension.dmts].first(where: { name.hasSuffix($0) }) { return match }
        guard name.hasSuffix(FileExtension.ts) else { return .none }
        let index = name.index(of: Text(".d."))
        return index < 0 ? .none : name.dropFirst(index)
    }

    var isDeclarationFile: Bool { !declarationFileExtension.isEmpty }
}
