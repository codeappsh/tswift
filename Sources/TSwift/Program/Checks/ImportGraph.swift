/// What the files of a program refer to, also when they come from an earlier run.
struct FileReferences {
    private let packages: SavedProgram?
    private let loose: [ProgramFile.Reference]

    init(_ program: Program) {
        packages = program.savedPackages
        loose = packages?.looseReferences ?? []
    }

    func keys(of file: ProgramFile) -> [PathKey] {
        guard let saved = file.saved, let packages else { return file.references.map(\.key) }
        return saved.references.map { $0 < packages.fileCount ? packages.file($0).key : loose[$0 - packages.fileCount].key }
    }
}

/// Which files of a program import which others.
struct ImportGraph {
    private let program: Program
    private let numbers: PathMap<Int>
    /// By the number of a file, those that refer to it.
    private var importers: [[Int]]

    /// Packages only matter when a file adds something to one of them, so they are left out otherwise.
    init(_ program: Program, withPackages: Bool) {
        self.program = program
        numbers = program.numbers
        importers = Array(repeating: [], count: program.files.count)
        let references = FileReferences(program)
        for (number, file) in program.files.enumerated() where withPackages || !file.isPartOfPackage {
            for key in references.keys(of: file) {
                if let target = numbers[key] { importers[target].append(number) }
            }
        }
    }

    /// These files and all that can see them: by importing them or a module they add to, directly or through others.
    func affected(by changed: [Int], augmented: (Int) -> [String]) -> Set<Int> {
        var affected = Set(changed)
        var rest = changed
        while let next = rest.popLast() {
            for file in importers[next] + augmented(next).compactMap({ numbers[$0] }) where affected.insert(file).inserted { rest.append(file) }
        }
        return affected
    }
}
