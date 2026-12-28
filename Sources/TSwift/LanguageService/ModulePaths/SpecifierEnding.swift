/// How the names of files end in imports.
enum SpecifierEnding {
    /// `./folder` for `./folder/index.ts`, and `./file`.
    case minimal
    /// `./folder/index`
    case index
    case jsExtension
    case tsExtension

    /// The endings that a file can use for its imports, the one it uses already first.
    static func allowed(in file: SourceFile, _ format: ModuleFormat, mode: ModuleKind) -> [SpecifierEnding] {
        let options = format.options
        let own = format.defaultResolutionMode
        let canNameSource = options.allowImportingTsExtensionsFrom(file.name)
        if (mode == .none ? own : mode) == .esNext, options.needsExtensions {
            return canNameSource ? [.tsExtension, .jsExtension] : [.jsExtension]
        }
        let preferred = preferred(in: file, options, mode: mode == .none ? own : mode)
        let source: [SpecifierEnding] = canNameSource ? [.tsExtension] : []
        return switch preferred {
        case .jsExtension: [.jsExtension] + source + [.minimal, .index]
        case .tsExtension: [.tsExtension, .minimal, .jsExtension, .index]
        case .index: [.index, .minimal] + source + [.jsExtension]
        case .minimal: [.minimal, .index] + source + [.jsExtension]
        }
    }

    private static func preferred(in file: SourceFile, _ options: CompilerOptions, mode: ModuleKind) -> SpecifierEnding {
        let used = used(in: file, skips: options.needsExtensions && mode == .commonJS)
        if mode == .esNext, options.needsExtensions {
            return options.getAllowImportingTsExtensions() && used != .jsExtension ? .tsExtension : .jsExtension
        }
        if options.getAllowImportingTsExtensions() { return used }
        // One import with an extension is enough to go by.
        let first = relativeImports(of: file).first
        return first.map { $0.hasExtension(among: FileExtension.typeScript + FileExtension.javaScript) } == true ? .jsExtension : .minimal
    }

    private static func used(in file: SourceFile, skips: Bool) -> SpecifierEnding {
        if skips { return .minimal }
        let names = relativeImports(of: file)
        if names.contains(where: { $0.hasExtension(among: FileExtension.typeScript) }) { return .tsExtension }
        return names.contains { $0.hasExtension(among: FileExtension.javaScript) } ? .jsExtension : .minimal
    }

    /// Without those that have no choice about their extension.
    private static func relativeImports(of file: SourceFile) -> [Text] {
        file.imports.map(\.text).filter { Path.isRelative($0.string) && !$0.hasExtension(among: FileExtension.neverOptional) }
    }
}

extension CompilerOptions {
    /// Whether ES modules have to name files in full, as Node wants it.
    var needsExtensions: Bool {
        let resolution = getModuleResolutionKind()
        return resolution >= .node16 && resolution <= .nodeNext
    }

    /// The extension of the file that a source file is compiled to. Nothing if it is none.
    func outputExtension(of name: String) -> Text {
        switch Text(name).knownExtension {
        case FileExtension.ts, FileExtension.dts: FileExtension.js
        case FileExtension.tsx: jsx == .preserve ? FileExtension.jsx : FileExtension.js
        case FileExtension.dmts, FileExtension.mts, FileExtension.mjs: FileExtension.mjs
        case FileExtension.dcts, FileExtension.cts, FileExtension.cjs: FileExtension.cjs
        case let other: other
        }
    }
}
