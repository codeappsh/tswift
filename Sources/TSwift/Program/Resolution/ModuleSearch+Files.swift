/// Files and folders at a known place.
extension ModuleSearch {
    /// Looks for a file, then for a folder that is a package or has an index.
    mutating func search(_ candidate: Candidate, _ kinds: Kinds, readsPackage: Bool = true) -> Found? {
        if !candidate.isDirectory {
            guard fileSystem.directoryExists(Path.directory(of: candidate.path)) else { return nil }
            if var found = searchFile(candidate, kinds) {
                if readsPackage { identifyPackage(of: &found) }
                return found
            }
        }
        guard !isESModule, fileSystem.directoryExists(candidate.path) else { return nil }
        return searchDirectory(candidate, kinds, readsPackage: readsPackage)
    }

    func searchFile(_ candidate: Candidate, _ kinds: Kinds) -> Found? {
        // First `./foo.js` as `./foo.ts`, then `./foo` as `./foo.ts`.
        if let found = searchExactFile(candidate, kinds) { return found }
        return isESModule ? nil : searchFile(candidate.path, writtenExtension: "", kinds)
    }

    /// The name has to have an extension, though not one of TypeScript.
    func searchExactFile(_ candidate: Candidate, _ kinds: Kinds) -> Found? {
        guard Path.hasExtension(candidate.path), let (stem, fileExtension) = Self.splitExtension(candidate.path) else { return nil }
        return searchFile(stem, writtenExtension: fileExtension, kinds)
    }

    private static let knownExtensions = [
        ".d.ts", ".d.mts", ".d.cts", ".mjs", ".mts", ".cjs", ".cts", ".ts", ".js", ".tsx", ".jsx", ".json",
    ]

    static func knownExtension(_ path: String) -> String? {
        let bytes = path.utf8
        // None is longer than six characters.
        guard let dot = bytes.suffix(6).lastIndex(of: UInt8(ascii: ".")) else { return nil }
        let last = String(path[dot...])
        guard knownExtensions.contains(last) else { return nil }
        let isDeclaration = last.hasSuffix("ts") && bytes[..<dot].suffix(2).elementsEqual(".d".utf8)
        return isDeclaration && last != ".tsx" ? ".d" + last : last
    }

    static func splitExtension(_ path: String) -> (stem: String, fileExtension: String)? {
        if let known = knownExtension(path) { return (String(path.dropLast(known.count)), known) }
        guard let dot = path.lastIndex(of: ".") else { return nil }
        return (String(path[..<dot]), String(path[dot...]))
    }

    /// Tries the extensions that stand for the one that was written.
    private func searchFile(_ stem: String, writtenExtension: String, _ kinds: Kinds) -> Found? {
        let isTypeScript = Self.isTypeScript(writtenExtension)
        func find(_ kind: Kinds, _ fileExtension: String, _ usesTSExtension: Bool = false) -> Found? {
            kinds.contains(kind) ? file(stem, fileExtension, usesTSExtension: usesTSExtension) : nil
        }
        switch writtenExtension {
        case ".mjs", ".mts", ".d.mts":
            return find(.typeScript, ".mts", isTypeScript) ?? find(.declaration, ".d.mts", isTypeScript) ?? find(.javaScript, ".mjs")
        case ".cjs", ".cts", ".d.cts":
            return find(.typeScript, ".cts", isTypeScript) ?? find(.declaration, ".d.cts", isTypeScript) ?? find(.javaScript, ".cjs")
        case ".json":
            return find(.declaration, ".d.json.ts") ?? find(.json, ".json")
        case ".tsx", ".jsx":
            return find(.typeScript, ".tsx", isTypeScript) ?? find(.typeScript, ".ts", isTypeScript)
                ?? find(.declaration, ".d.ts", isTypeScript) ?? find(.javaScript, ".jsx") ?? find(.javaScript, ".js")
        case ".ts", ".d.ts", ".js", "":
            return find(.typeScript, ".ts", isTypeScript) ?? find(.typeScript, ".tsx", isTypeScript)
                ?? find(.declaration, ".d.ts", isTypeScript) ?? find(.javaScript, ".js") ?? find(.javaScript, ".jsx")
                ?? (isForConfiguration ? file(stem, ".json", usesTSExtension: false) : nil)
        default: return find(.declaration, ".d\(writtenExtension).ts")
        }
    }

    private static func isTypeScript(_ fileExtension: String) -> Bool {
        [".ts", ".tsx", ".d.ts", ".mts", ".d.mts", ".cts", ".d.cts"].contains(fileExtension)
    }

    private func file(_ stem: String, _ fileExtension: String, usesTSExtension: Bool) -> Found? {
        existing(stem + fileExtension).map {
            Found(path: $0, fileExtension: fileExtension, usesTSExtension: !hasConfiguredExtension && usesTSExtension)
        }
    }

    /// The path if there is such a file, or that of a variant such as `foo.ios.ts` if the options ask for them.
    func existing(_ path: String) -> String? {
        if options.moduleSuffixes.isEmpty { return fileSystem.fileExists(path) ? path : nil }
        let fileExtension = Self.knownExtension(path) ?? ""
        let stem = path.dropLast(fileExtension.count)
        return options.moduleSuffixes.lazy.map { "\(stem)\($0.string)\(fileExtension)" }.first { fileSystem.fileExists($0) }
    }

    // MARK: Folders

    mutating func searchDirectory(_ candidate: Candidate, _ kinds: Kinds, readsPackage: Bool = true) -> Found? {
        searchDirectory(candidate.path, kinds, readsPackage ? resolver.packages.info(in: candidate.path) : nil)
    }

    /// Looks where `package.json` says, then for an index.
    mutating func searchDirectory(_ directory: String, _ kinds: Kinds, _ package: PackageInfo?) -> Found? {
        let main = package.flatMap { $0.directory == directory ? mainFile(of: $0, kinds) : nil }
        let index = Candidate(path: Path.join(directory, isForConfiguration ? "tsconfig" : "index"))
        if let paths = package?.versionPaths, main.map({ $0.path.hasPrefix(directory + "/") || $0.path == directory }) ?? true {
            let file = String((main ?? index).path.dropFirst(directory.count + 1))
            let found = search(paths, for: file, in: directory, kinds) { $0.searchMainFile($1, $2, package) }
            if let found { return found }
        }
        if let main, let found = searchMainFile(main, kinds, package) { return found }
        // ES modules do not look for an index.
        guard !isESModule, fileSystem.directoryExists(directory) else { return nil }
        return searchFile(index, kinds)
    }

    private func mainFile(of package: PackageInfo, _ kinds: Kinds) -> Candidate? {
        let field: String?
        if isForConfiguration {
            field = package.configuration
        } else if kinds.contains(.declaration), let types = [package.typings, package.types].compactMap(\.self).first(where: { !$0.isEmpty }) {
            field = types
        } else {
            field = kinds == .json ? nil : package.main
        }
        guard let field, !field.isEmpty else { return nil }
        return Candidate(field, in: package.directory)
    }

    private mutating func searchMainFile(_ candidate: Candidate, _ kinds: Kinds, _ package: PackageInfo?) -> Found? {
        if let found = searchConfiguredFile(candidate, kinds) { return found }
        let saved = (isESModule, hasConfiguredExtension)
        defer { (isESModule, hasConfiguredExtension) = saved }
        hasConfiguredExtension = true
        // In CommonJS packages, `main` can leave out the extension.
        if let package, package.type != "module" { isESModule = false }
        // `types` may also name a file that is not a declaration file.
        return search(candidate, kinds == .declaration ? .typed : kinds, readsPackage: false)
    }

    /// For a path from `package.json`, which can have the extension of a TypeScript file.
    func searchConfiguredFile(_ candidate: Candidate, _ kinds: Kinds, pattern: String = "") -> Found? {
        if candidate.isDirectory { return nil }
        let fileExtension = Self.knownExtension(candidate.path) ?? ""
        let isDeclaration = fileExtension.hasPrefix(".d.") || Text(candidate.path).isDeclarationFile
        let isSource = !isDeclaration && Self.isTypeScript(fileExtension)
        if isSource && kinds.contains(.typeScript) || isDeclaration && kinds.contains(.declaration) {
            guard let path = existing(candidate.path) else { return nil }
            let found = Text(path).typeScriptExtension.string
            // With a star at the end of the pattern, the extension comes from the import.
            return Found(path: path, fileExtension: found, usesTSExtension: pattern.hasSuffix("*") && !found.isEmpty)
        }
        if isForConfiguration, kinds.contains(.json), fileExtension == ".json", let path = existing(candidate.path) {
            return Found(path: path, fileExtension: ".json")
        }
        return searchExactFile(candidate, kinds)
    }
}
