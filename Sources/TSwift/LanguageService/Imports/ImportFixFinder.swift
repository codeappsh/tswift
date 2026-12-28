/// Finds the ways to import something into one file. Must run inside of its checker.
final class ImportFixFinder {
    let program: Program
    let checker: Checker
    let file: ProgramFile
    let source: SourceFileNode
    let packages: [PackageExports]
    let paths: ImportPathCache
    let isJavaScript: Bool

    lazy var existingImports = findExistingImports()
    private lazy var writer = ImportPathWriter(program: program, importer: source, requestedMode: .none, needsExtension: false)
    private lazy var endings = writer.endings(for: .none)
    private lazy var conditions = Set(program.resolver.conditions(for: program.getDefaultResolutionModeForFile(source)))
    private lazy var usesRequire = findUsesRequire()
    private lazy var hasImportEquals = source.statements.nodes.contains {
        $0.kind == .importEqualsDeclaration && !$0.asImportEqualsDeclaration.moduleReference.isMissing
    }
    private lazy var needsCommonJS = program.options.verbatimModuleSyntax.isTrue && program.getEmitModuleFormatOfFile(source) == .commonJS

    init(_ file: ProgramFile, _ program: Program, _ checker: Checker, _ packages: [PackageExports], _ paths: ImportPathCache) {
        (self.program, self.checker, self.packages, self.paths) = (program, checker, packages, paths)
        (self.file, source) = (file, file.source.node.asSourceFile)
        isJavaScript = Text(file.path).hasExtension(among: FileExtension.javaScript)
    }

    /// - Parameter isTag: Whether it is for the name of a JSX element, where names in lower case mean something else.
    func fixes(for export: ModuleExport, isTag: Bool, allowsType: Bool) -> [ImportFix] {
        var fixes: [ImportFix] = []
        if let fix = existingNamespace(for: export) { fixes.append(fix) }
        if let fix = existingImport(for: export, allowsType) { return fixes + [fix] }
        guard let path = path(to: export) else { return fixes }
        if isJavaScript, !export.hasValue, !export.isUnknown { return [ImportFix(kind: .qualifyType, name: export.name, path: path)] }
        var name = export.name
        if isTag, isIntrinsicJsxName(Text(name)) {
            guard export.isRenameable else { return [] }
            name = name.prefix(1).uppercased() + name.dropFirst()
        }
        return fixes + [ImportFix(kind: .addNew, name: name, path: path, form: form(for: export), typeUse: typeUse(export, allowsType),
                                  usesRequire: usesRequire)]
    }

    func typeUse(_ export: ModuleExport, _ allowsType: Bool) -> ImportFix.TypeUse {
        if !allowsType { return .notAllowed }
        let isPureType = program.options.verbatimModuleSyntax.isTrue && (export.isTypeOnly || !export.hasValue)
        return isPureType || export.isTypeOnly && export.hasValue ? .required : .allowed
    }

    // MARK: The form

    /// - Parameter isStatement: Whether the user has written `import` already.
    func form(for export: ModuleExport, isStatement: Bool = false) -> ImportFix.Form {
        if needsCommonJS { return .commonJS }
        switch export.syntax {
        case .defaultModifier, .defaultDeclaration: return .default
        case .named: return export.id.name == "default" ? .default : .named
        case .modifier, .star, .exportsProperty: return .named
        case .equals, .moduleExports:
            // The members of what is exported have names of their own.
            if export.id.name != "export=" { return .named }
            if hasImportEquals { return .commonJS }
            return file.source.isExternalModule || isStatement || !isJavaScript ? .default : .commonJS
        }
    }

    private func findUsesRequire() -> Bool {
        if !isJavaScript { return false }
        if let answer = Self.usesRequire(file.source, program.options) { return answer }
        switch program.getImpliedNodeFormatForEmit(source) {
        case .commonJS: return true
        case .esNext: return false
        default: break
        }
        if !program.options.configFilePath.isEmpty { return program.options.getEmitModuleKind() < .es2015 }
        for other in program.files where other !== file && !Path.isInPackages(other.path) && other.source.node.asSourceFile.scriptKind.isJavaScript {
            if let answer = Self.usesRequire(other.source, program.options) { return answer }
        }
        return true
    }

    /// Nothing if a file has both `import` and `require`, or none of them.
    private static func usesRequire(_ file: SourceFile, _ options: CompilerOptions) -> Bool? {
        let hasRequire = file.commonJSModuleIndicator.exists
        return hasRequire == file.hasImportOrExport ? nil : hasRequire
    }

    // MARK: The path

    func path(to export: ModuleExport) -> String? {
        if export.isUnresolved { return Path.relative(export.moduleFile, from: Path.directory(of: file.path)) }
        if export.id.module.isAmbient { return export.id.module.name }
        if export.package.isEmpty { return paths.path(to: export.moduleKey) { writer.editingPath(to: export.moduleFile) } }
        return packagePath(to: export.fileKey) ?? packagePath(to: export.moduleKey)
    }

    private func packagePath(to file: PathKey) -> String? {
        paths.path(to: file, inPackage: true) {
            // A package can be a part of another one, where its path is longer.
            let names = packages.compactMap { package in
                package.entryPoints[file]?.first { $0.isReachable(with: conditions) }.map { writer.name(of: $0, endings[0]) }
            }
            return names.min { Path.partCount($0) < Path.partCount($1) }
        }
    }
}

/// The paths by which one file imports others, as they are asked for with every key.
final class ImportPathCache {
    fileprivate struct Known {
        var paths: PathMap<String?> = [:]
        /// The exports of one file come one after another.
        var last: (file: PathKey, path: String?)?
    }

    private var own = Known()
    /// A file can be part of the project and also of a package that is linked to it.
    private var packaged = Known()

    func path(to file: PathKey, inPackage isInPackage: Bool = false, _ find: () -> String?) -> String? {
        isInPackage ? packaged.path(to: file, find) : own.path(to: file, find)
    }
}

extension ImportPathCache.Known {
    fileprivate mutating func path(to file: PathKey, _ find: () -> String?) -> String? {
        if let last, last.file == file { return last.path }
        let path = paths[file] ?? find()
        paths[file] = .some(path)
        last = (file, path)
        return path
    }
}

extension SourceFile {
    /// Whether it says itself that it is a module, and not only the options do.
    var hasImportOrExport: Bool {
        if externalModuleIndicator.exists, externalModuleIndicator.kind != .sourceFile { return true }
        return imports.contains { specifier in
            let parent = specifier.parent
            return [.importDeclaration, .jsImportDeclaration, .exportDeclaration, .externalModuleReference].contains(parent.kind)
        }
    }
}
