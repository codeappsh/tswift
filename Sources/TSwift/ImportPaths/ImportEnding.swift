/// How the path in an import ends.
enum ImportEnding {
    /// Neither an extension nor `/index`.
    case minimal
    case index
    case javaScript
    case typeScript
}

extension ImportPathWriter {
    /// The endings that work for a kind of import, with the best one first.
    func endings(for requested: ModuleKind) -> [ImportEnding] {
        let mode = requested == .none ? program.getDefaultResolutionModeForFile(importer) : requested
        let mayUseTypeScript = options.allowImportingTsExtensionsFrom(importer.fileName)
        if mode == .esNext, isForNode { return mayUseTypeScript ? [.typeScript, .javaScript] : [.javaScript] }
        switch preferredEnding(mode) {
        case .javaScript: return mayUseTypeScript ? [.javaScript, .typeScript, .minimal, .index] : [.javaScript, .minimal, .index]
        case .typeScript: return [.typeScript, .minimal, .javaScript, .index]
        case .index: return mayUseTypeScript ? [.index, .minimal, .typeScript, .javaScript] : [.index, .minimal, .javaScript]
        case .minimal: return mayUseTypeScript ? [.minimal, .index, .typeScript, .javaScript] : [.minimal, .index, .javaScript]
        }
    }

    private var isForNode: Bool { (.node16 ... .nodeNext).contains(options.getModuleResolutionKind()) }

    private func preferredEnding(_ mode: ModuleKind) -> ImportEnding {
        guard options.getAllowImportingTsExtensions() else { return needsExtension || importsHaveExtensions ? .javaScript : .minimal }
        let used = usedEnding(mode)
        return needsExtension && used != .javaScript ? .typeScript : used
    }

    /// The relative imports of the file that could do without an extension.
    private var telling: some Sequence<Text> {
        importer.imports.lazy.map(\.text).filter { $0.isRelativePath && !$0.hasExtension(among: FileExtension.neverOptional) }
    }

    private var importsHaveExtensions: Bool {
        telling.first { _ in true }.map { $0.hasExtension(among: FileExtension.typeScript + FileExtension.javaScript) } ?? false
    }

    private func usedEnding(_ mode: ModuleKind) -> ImportEnding {
        // The imports of the file say nothing about calls of `require`.
        if isForNode, mode == .commonJS { return .minimal }
        if telling.contains(where: { $0.hasExtension(among: FileExtension.typeScript) }) { return .typeScript }
        return telling.contains { $0.hasExtension(among: FileExtension.javaScript) } ? .javaScript : .minimal
    }

    // MARK: Changing the end

    /// Gives an import of the file at `source` the first of the endings that fits.
    func withEnding(_ path: String, of source: String, _ endings: [ImportEnding]) -> String {
        let fileExtension = Text(path).knownExtension
        let bare = String(path.dropLast(fileExtension.count))
        let javaScript = bare + javaScriptExtension(for: path)
        let firstJS = endings.firstIndex(of: .javaScript) ?? -1
        switch fileExtension {
        case .none, FileExtension.json, FileExtension.mjs, FileExtension.cjs: return path
        case FileExtension.dmts, FileExtension.dcts: return javaScript
        case FileExtension.mts, FileExtension.cts:
            return endings.firstIndex(of: .typeScript).map { $0 < firstJS } == true ? path : javaScript
        case FileExtension.ts:
            // The types of a file that is not code, such as `style.d.css.ts`.
            if let described = Self.describedFile(path) { return described }
        default: break
        }
        switch endings[0] {
        case .minimal:
            guard bare.hasSuffix("/index") else { return bare }
            return isFile(Path.directory(of: source)) ? bare : String(bare.dropLast(6))
        case .index: return bare
        case .javaScript: return javaScript
        case .typeScript:
            guard Text(path).isDeclarationFile else { return path }
            let withoutExtension = endings.firstIndex { $0 == .minimal || $0 == .index }
            return withoutExtension.map { $0 < firstJS } == true ? bare : javaScript
        }
    }

    private static func describedFile(_ path: String) -> String? {
        guard Path.has(path, ".d."), let start = path.firstRange(of: ".d.") else { return nil }
        let name = path.dropLast(3)
        return name.lastIndex(of: ".").map { "\(path[..<start.lowerBound])\(name[$0...])" }
    }

    /// The extension of the JavaScript that a file is compiled to, or describes.
    func javaScriptExtension(for path: String) -> String {
        switch Text(path).knownExtension {
        case FileExtension.ts, FileExtension.dts, FileExtension.js: ".js"
        case FileExtension.tsx: options.jsx == .preserve ? ".jsx" : ".js"
        case FileExtension.jsx: ".jsx"
        case FileExtension.json: ".json"
        case FileExtension.dmts, FileExtension.mts, FileExtension.mjs: ".mjs"
        case FileExtension.dcts, FileExtension.cts, FileExtension.cjs: ".cjs"
        default: ""
        }
    }

    /// Whether a folder's name could also mean a file next to it.
    private func isFile(_ folder: String) -> Bool {
        let extensions = FileExtension.typeScript + FileExtension.javaScript + [Text(".node"), FileExtension.json]
        return extensions.contains { program.resolver.fileSystem.fileExists(folder + $0.string) }
    }
}
