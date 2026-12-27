/// Decides which files of a program can be saved, and what has to stay the same for them.
///
/// A saved file must mean the same in every later run. That holds for packages and libraries without any errors, whose
/// imports lead to packages again. What they refer to only depends on folders of packages, and on whether the folders
/// above have packages of their own.
struct SavedSelection {
    private let program: Program
    private let fileSystem: DiskFileSystem
    private let options: CompilerOptions

    init(_ program: Program, _ fileSystem: DiskFileSystem) {
        (self.program, self.fileSystem, options) = (program, fileSystem, program.options)
    }

    /// Options that make packages depend on the project.
    static func allows(_ options: CompilerOptions) -> Bool {
        options.rootDirs.isEmpty && options.typeRoots.isNone && !options.libReplacement.isTrue && !options.preserveSymlinks.isTrue
    }

    var files: [ProgramFile] { (program.files + program.unusedFiles).filter(canSave) }

    // MARK: Files

    private func canSave(_ file: ProgramFile) -> Bool {
        let source = file.source
        guard file.isLibrary || Path.isInPackages(file.path), source.isDeclarationFile, source.scriptKind == .ts,
              file.jsxRuntimeImport.isNone, file.importHelpersImport.isNone else { return false }
        let hasErrors = [source.diagnostics, source.jsDiagnostics, source.jsDocDiagnostics, source.bindDiagnostics, file.diagnostics]
            .contains { !$0.isEmpty }
        if hasErrors || !source.directives.isEmpty || source.checkJSDirective != nil || !source.reparsedClones.isEmpty
            || !source.patternModules.isEmpty || !source.pragmas.allSatisfy({ $0.name == .reference }) { return false }
        return [file.modules, file.typeReferences].allSatisfy { $0.allSatisfy { isSettled($0.name.string, $1, from: file.path) } }
    }

    /// Whether a name leads to the same place for as long as the packages stay as they are.
    private func isSettled(_ name: String, _ module: ResolvedModule, from path: String) -> Bool {
        if !module.problems.isEmpty || !options.paths.isEmpty && options.paths.best(for: name) != nil { return false }
        if module.isResolved { return Path.isInPackages(module.fileName.string) }
        return Path.isRelative(name) || !leadsToProject(PackageName.split(name).package, from: Path.directory(of: path))
    }

    /// Whether a package is a link to a folder of the project. A file may be added there at any time.
    private func leadsToProject(_ package: String, from folder: String) -> Bool {
        var folder = folder
        while true {
            let place = folder == "/" ? "/node_modules/\(package)" : "\(folder)/node_modules/\(package)"
            if fileSystem.directoryExists(place), !Path.isInPackages(fileSystem.realPath(place) + "/") { return true }
            let parent = Path.directory(of: folder)
            if parent.isEmpty || parent == folder { return false }
            folder = parent
        }
    }

    // MARK: Conditions

    /// What the saved files rely on.
    func conditions(for files: [ProgramFile]) -> [SavedCondition] {
        let above = foldersAbove(files)
        var conditions = files.map { SavedCondition(.file, $0.path) }
        conditions += (options.configuration?.allPaths ?? []).map { SavedCondition(.file, $0) }
        for (path, folder) in fileSystem.listedFolders where Path.isInPackages(path + "/") {
            conditions.append(SavedCondition(.folder, path, contents: folder.contentsHash(in: path)))
        }
        for folder in above {
            let start = folder == "/" ? "" : folder
            conditions += ["node_modules", "package.json"].map { SavedCondition(.kind, "\(start)/\($0)") }
        }
        conditions += program.resolver.packages.directories.filter { above.contains($0) || Path.isInPackages($0 + "/") }
            .map { SavedCondition(.file, $0 == "/" ? "/package.json" : "\($0)/package.json") }
        return conditions
    }

    /// The folders outside of packages where a search that starts at one of the files comes by.
    private func foldersAbove(_ files: [ProgramFile]) -> Set<String> {
        var above: Set<String> = []
        for file in files {
            guard let start = file.path.firstRange(of: "/node_modules/")?.lowerBound else { continue }
            var folder = String(file.path[..<start])
            while above.insert(folder.isEmpty ? "/" : folder).inserted, !folder.isEmpty, folder != "/" { folder = Path.directory(of: folder) }
        }
        return above
    }
}
