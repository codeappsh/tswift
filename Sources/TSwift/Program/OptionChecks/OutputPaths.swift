/// Where the compiled files of a program go.
struct OutputPaths {
    private let options: CompilerOptions
    private let files: [ProgramFile]
    /// The files that something is written for.
    private(set) var emittedFiles: [ProgramFile] = []
    /// What the layout below the output directory starts from.
    private(set) var sourceDirectory = ""

    init(_ options: CompilerOptions, _ files: [ProgramFile], directory: String) {
        self.options = options
        self.files = files
        let fixedDirectory = options.rootDir.isEmpty ? options.configuration?.folder : options.rootDir.string
        sourceDirectory = fixedDirectory ?? ""
        emittedFiles = files.filter { $0.isJSON ? isMoved($0, hasFixedDirectory: fixedDirectory != nil) : Self.isEmitted($0, options) }
        if fixedDirectory == nil { sourceDirectory = Self.commonDirectory(of: emittedFiles) ?? directory }
    }

    var inputs: [String] { files.map(\.path) }

    /// The deepest folder that all of the files are in.
    static func commonDirectory(of files: [ProgramFile]) -> String? {
        var common: [Substring]?
        for file in files {
            let parts = Path.directory(of: file.path).split(separator: "/")
            common = common.map { common in zip(common, parts).prefix { $0 == $1 }.map(\.0) } ?? parts
        }
        return common.map { "/" + $0.joined(separator: "/") }
    }

    /// Whether code comes from a file, and so whether it can have a declaration file.
    static func isEmitted(_ file: ProgramFile, _ options: CompilerOptions) -> Bool {
        if file.source.node.asSourceFile.isDeclarationFile || file.isLibrary || Path.isInPackages(file.path) { return false }
        if options.noEmitForJsFiles.isTrue && file.source.node.isInJavaScriptFile { return false }
        return true
    }

    /// JSON files are only copied, when there is somewhere else to copy them to.
    private func isMoved(_ file: ProgramFile, hasFixedDirectory: Bool) -> Bool {
        if !Self.isEmitted(file, options) || options.outDir.isEmpty { return false }
        return !hasFixedDirectory || moved(file.path, to: options.outDir) != file.path
    }

    private func moved(_ path: String, to directory: Text) -> String {
        guard !directory.isEmpty, let relative = Path.relative(path, below: sourceDirectory) else { return path }
        return Path.join(directory.string, relative)
    }

    /// Everything that is written for a file.
    func outputs(of file: ProgramFile) -> [String] {
        var outputs: [String] = []
        let output = moved(file.path, to: options.outDir).withoutExtension + codeExtension(of: file.path)
        if !options.emitDeclarationOnly.isTrue && !(file.isJSON && output == file.path) {
            outputs.append(output)
            if !file.isJSON && options.sourceMap.isTrue && !options.inlineSourceMap.isTrue { outputs.append(output + ".map") }
        }
        if options.getEmitDeclarations() && !file.isJSON {
            let directory = options.declarationDir.isEmpty ? options.outDir : options.declarationDir
            let declarations = moved(file.path, to: directory).withoutExtension + declarationExtension(of: file.path)
            outputs.append(declarations)
            if options.declarationMap.isTrue { outputs.append(declarations + ".map") }
        }
        return outputs
    }

    /// The code and the declarations for a file, wherever it is.
    func files(for path: String) -> (code: String, declarations: String) {
        let directory = options.declarationDir.isEmpty ? options.outDir : options.declarationDir
        return (moved(path, to: options.outDir).withoutExtension + codeExtension(of: path),
                moved(path, to: directory).withoutExtension + declarationExtension(of: path))
    }

    /// The file that keeps what is known for the next time.
    var buildInfo: String? {
        guard options.incremental.isTrue || options.composite.isTrue else { return nil }
        if !options.tsBuildInfoFile.isEmpty { return options.tsBuildInfoFile.string }
        guard let configuration = options.configuration?.path else { return nil }
        var path = configuration
        if !options.outDir.isEmpty {
            let relative = options.rootDir.isEmpty ? nil : Path.relative(configuration, below: options.rootDir.string)
            path = Path.join(options.outDir.string, relative ?? Path.fileName(of: configuration))
        }
        return path.withoutExtension + ".tsbuildinfo"
    }

    private func codeExtension(of path: String) -> String {
        if path.hasSuffix(".json") { return ".json" }
        if options.jsx == .preserve && path.hasSuffix("sx") { return ".jsx" }
        if path.hasSuffix(".mts") || path.hasSuffix(".mjs") { return ".mjs" }
        return path.hasSuffix(".cts") || path.hasSuffix(".cjs") ? ".cjs" : ".js"
    }

    private func declarationExtension(of path: String) -> String {
        if path.hasSuffix(".mts") || path.hasSuffix(".mjs") { return ".d.mts" }
        return path.hasSuffix(".cts") || path.hasSuffix(".cjs") ? ".d.cts" : ".d.ts"
    }
}

extension ProgramFile {
    var path: String { source.options.fileName }
    var isJSON: Bool { path.hasSuffix(".json") }
}

extension String {
    fileprivate var withoutExtension: String {
        guard let dot = utf8.lastIndex(of: UInt8(ascii: ".")), !self[dot...].contains("/") else { return self }
        return String(self[..<dot])
    }
}
