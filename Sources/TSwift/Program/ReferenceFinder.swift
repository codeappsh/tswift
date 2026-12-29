/// Works out what a file refers to: other files, packages with types, libraries and modules.
struct ReferenceFinder {
    let file: ProgramFile
    let loader: ProgramLoader
    let resolver: ModuleResolver
    let memory: ProgramMemory
    private let options: CompilerOptions
    /// Where to look for modules from. For what was built from another project, that is where its source is.
    private let path: String

    private var references: [ProgramFile.Reference] = []
    private var modules: [ProgramFile.ResolutionKey: ResolvedModule] = [:]
    private var typeReferences: [ProgramFile.ResolutionKey: ResolvedModule] = [:]

    private var source: SourceFile { file.source }

    init(file: ProgramFile, loader: ProgramLoader, resolver: ModuleResolver, memory: ProgramMemory) {
        let origin = loader.references?.origin(of: file.path)
        (self.file, self.loader, self.memory) = (file, loader, memory)
        (self.resolver, options) = (origin?.project.resolver ?? resolver, origin?.project.options ?? loader.options)
        path = origin?.source ?? file.path
    }

    mutating func find() {
        if !loader.options.noResolve.isTrue {
            for reference in source.referencedFiles { addFile(reference) }
            for reference in source.typeReferences { addTypes(reference) }
        }
        if !loader.options.noLib.isTrue { for reference in source.libReferences { addLibrary(reference) } }
        addModules()
        file.refer(to: references, modules: ModuleTable(modules), typeReferences: ModuleTable(typeReferences))
    }

    private func report(_ message: Message, _ range: TextRange, _ arguments: [String] = []) {
        let diagnostic = Diagnostic(message, range, arguments)
        diagnostic.file = source.node.asSourceFile
        file.diagnostics.append(diagnostic)
    }

    // MARK: Comments

    private mutating func addFile(_ reference: FileReference) {
        let target = Path.join(Path.directory(of: file.path), reference.fileName)
        switch SourceFileLookup(options: loader.options, fileSystem: loader.fileSystem).find(target, named: reference.fileName) {
        case .success(file.path): report(.a_file_cannot_have_a_reference_to_itself, reference.range)
        case .success(let found): references.append(ProgramFile.Reference(path: found))
        case .failure(let problem): report(problem.message, reference.range, problem.arguments)
        }
    }

    private mutating func addTypes(_ reference: FileReference) {
        let mode: ModuleKind = switch reference.resolutionMode {
        case .none: file.format(options).defaultResolutionMode
        case .commonJS: .commonJS
        case .esm: .esNext
        }
        let resolved = resolver.resolveTypeReference(reference.fileName, from: path, mode: mode)
        typeReferences[ProgramFile.ResolutionKey(name: Text(reference.fileName), mode: mode)] = resolved
        if resolved.isResolved {
            references.append(ProgramFile.Reference(
                path: resolved.fileName.string, package: resolved.package, isExternal: resolved.isExternalLibrary))
        } else {
            report(.cannot_find_type_definition_file_for_0, reference.range, [reference.fileName])
        }
    }

    private mutating func addLibrary(_ reference: FileReference) {
        if let name = StandardLibrary.fileName(for: reference.fileName) {
            references.append(loader.library(name, resolver))
        } else {
            report(.cannot_find_lib_definition_for_0, reference.range, [reference.fileName])
        }
    }

    // MARK: Modules

    private mutating func addModules() {
        let format = file.format(options)
        addUnwrittenImports()
        for specifier in [file.importHelpersImport, file.jsxRuntimeImport] where specifier.exists {
            addModule(specifier, format, isUnwritten: true)
        }
        for specifier in source.imports { addModule(specifier, format) }
        for name in source.moduleAugmentations where name.kind == .stringLiteral { addModule(name, format, isAugmentation: true) }
    }

    private func addUnwrittenImports() {
        let isJavaScript = source.scriptKind.isJavaScript
        let isModule = !source.isDeclarationFile && (options.getIsolatedModules() || source.isExternalModule)
        if options.importHelpers.isTrue, isJavaScript || isModule { file.importHelpersImport = memory.makeImport(of: "tslib", in: source) }
        if isJavaScript || source.scriptKind == .tsx, let name = JSXRuntime.module(for: source, options) {
            file.jsxRuntimeImport = memory.makeImport(of: name, in: source)
        }
    }

    private mutating func addModule(_ specifier: Node, _ format: ModuleFormat, isUnwritten: Bool = false, isAugmentation: Bool = false) {
        let name = specifier.text
        if name.isEmpty || isSourcePhaseImport(specifier.parent) { return }
        let key = ProgramFile.ResolutionKey(name: name, mode: format.resolutionMode(at: specifier))
        if modules[key] != nil, !isAugmentation { return }
        // The file declares this module itself.
        if source.ambientModuleNames.contains(name.string) {
            modules[key] = ResolvedModule()
            return
        }
        let module = resolver.resolveModule(name, from: path, mode: key.mode)
        modules[key] = module
        if !module.isResolved { return }
        // What a file adds to a module does not bring that module in, and neither does an import in a comment of a TypeScript file.
        let isInComment = !isUnwritten && !source.scriptKind.isJavaScript && specifier.flags.has(.jsDoc)
        if isAugmentation || options.noResolve.isTrue || isInComment || !isLoaded(module) {
            if !module.isExternalLibrary { file.unfollowed.append(module.fileName) }
            return
        }
        references.append(ProgramFile.Reference(
            path: module.fileName.string, package: module.package, isExternal: module.isExternalLibrary))
    }

    /// Whether the program is to have the file of a module, rather than an error about it.
    private func isLoaded(_ module: ResolvedModule) -> Bool {
        let scripts = [FileExtension.js, FileExtension.jsx, FileExtension.mjs, FileExtension.cjs]
        let isScript = scripts.contains(module.fileExtension)
        if isScript, !options.getAllowJS() { return false }
        // Packages are seldom written with checking in mind, so their JavaScript is not followed.
        if isScript, module.isExternalLibrary, options.maxNodeModuleJsDepth == 0, Path.isInPackages(module.fileName.string) { return false }
        return module.problem(options, isInDeclarationFile: source.isDeclarationFile) == nil
    }
}

/// The module that JSX is compiled to calls of.
enum JSXRuntime {
    static func module(for file: SourceFile, _ options: CompilerOptions) -> String? {
        func argument(_ name: Pragma.Name) -> String? { file.pragmas.last { $0.name == name }?.arguments["factory"]?.value }
        let runtime = argument(.jsxRuntime)
        let source = argument(.jsxImportSource)
        if runtime == "classic" { return nil }
        let isAutomatic = options.jsx == .reactJSX || options.jsx == .reactJSXDev || !options.jsxImportSource.isEmpty
        guard isAutomatic || source != nil || runtime == "automatic" else { return nil }
        let base = source ?? (options.jsxImportSource.isEmpty ? "react" : options.jsxImportSource.string)
        return base + (options.jsx == .reactJSXDev ? "/jsx-dev-runtime" : "/jsx-runtime")
    }
}
