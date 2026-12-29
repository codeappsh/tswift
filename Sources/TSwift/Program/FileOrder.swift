/// Puts the files of a program in order: the libraries by their rank, then every other file after those it refers to.
///
/// When a package is installed several times in one version, the first one stands for all: `copies` tells which.
struct FileOrder {
    private let loaded: [ProgramFile?]
    private let saved: SavedProgram?
    /// The libraries that saved files refer to but that were not saved themselves.
    private let looseLibraries: [String?]
    /// The package that each entry file of one is from, by the numbers of the files. Empty if they do not matter.
    private var packages: [PackageID?] = []

    private var isSeen: [Bool]
    private var entries: [PackageID: ProgramFile] = [:]
    private var libraries: [(priority: Int, file: ProgramFile)] = []
    private var others: [ProgramFile] = []
    private var isUsed: [Bool]
    private var casings: FileCasings
    private(set) var copies: PathMap<ProgramFile> = [:]
    private var depths: ImportDepths

    /// - Parameter files: By their numbers, with nothing for saved files and those that are not there.
    init(files: [ProgramFile?], saved: SavedProgram?, mergesPackages: Bool, checksCasing: Bool) {
        (loaded, self.saved) = (files, saved)
        let loose = saved?.looseReferences ?? []
        looseLibraries = loose.map(\.library)
        isSeen = Array(repeating: false, count: files.count)
        isUsed = isSeen
        depths = ImportDepths(count: files.count)
        casings = FileCasings(reports: checksCasing)
        guard mergesPackages else { return }
        packages = Array(repeating: nil, count: files.count)
        for (index, reference) in loose.enumerated() { note(reference.package, savedCount + index) }
        for file in files {
            for reference in file?.references ?? [] { note(reference.package, reference.number) }
        }
    }

    private var savedCount: Int { saved?.fileCount ?? 0 }

    private mutating func note(_ package: PackageID, _ number: Int) {
        if packages[number] == nil, !package.name.isEmpty { packages[number] = package }
    }

    // Swift's sort keeps the order of equals.
    var files: [ProgramFile] { libraries.sorted { $0.priority < $1.priority }.map(\.file) + others }

    var casingDiagnostics: [Diagnostic] { casings.diagnostics }

    var unusedFiles: [ProgramFile] { loaded.indices.compactMap { isUsed[$0] ? nil : loaded[$0] } }

    mutating func follow(_ roots: [ProgramFile.Reference]) {
        if !packages.isEmpty { for root in roots { note(root.package, root.number) } }
        for root in roots { visit(root.number, root.library, from: nil, isRoot: true) }
        markOwnFiles(roots)
    }

    /// Marks the files that import the most of the program, and what they import themselves, among those to check.
    ///
    /// These are entry points and the tests of whole services. Their depth has to be nearly that of the deepest: a fixed
    /// distance from it would take in most of a shallow program.
    func markTop(_ isChecked: (ProgramFile) -> Bool) {
        let checked = loaded.indices.filter { number in isUsed[number] && loaded[number].map(isChecked) == true }
        let deepest = checked.lazy.map { depths[$0] }.max() ?? 0
        let least = max((deepest * 95 + 99) / 100, 1)
        for number in checked where depths[number] >= least {
            let file = loaded[number].unsafelyUnwrapped
            file.isAtTop = true
            for reference in file.references { loaded[reference.number]?.isAtTop = true }
        }
    }

    /// Marks what the project gets to without going through a package.
    private func markOwnFiles(_ roots: [ProgramFile.Reference]) {
        var waiting = roots
        while let reference = waiting.popLast() {
            guard !reference.isExternal, let file = loaded[reference.number], file.isFromPackage else { continue }
            file.isFromPackage = false
            waiting += file.references
        }
    }

    private mutating func visit(_ number: Int, _ library: String?, from importer: ProgramFile?, isRoot: Bool = false) {
        if !isRoot { loaded[number]?.isUsed = true }
        if let importer, let file = loaded[number], file.importer == nil { file.importer = importer }
        if isSeen[number] {
            casings.reportCopy(number, from: importer)
            return
        }
        isSeen[number] = true
        let savedFile = number < savedCount ? saved?.file(number) : nil
        guard savedFile != nil || loaded[number] != nil else { return }
        let package = packages.isEmpty ? nil : packages[number] ?? savedFile?.package
        if let package, let first = entries[package] {
            copies[savedFile?.path ?? loaded[number].unsafelyUnwrapped.path] = first
            first.isUsed = true
            return
        }
        let file = savedFile.map(ProgramFile.init) ?? loaded[number].unsafelyUnwrapped
        if let first = casings.first(for: file, number) {
            copies[file.path] = first
            first.isUsed = true
            casings.reportCopy(number, from: importer)
            return
        }
        isUsed[number] = true
        if let package { entries[package] = file }
        depths.start(number)
        if let savedFile {
            for other in savedFile.references {
                visit(other, savedLibrary(other), from: nil)
                depths.note(other, importedBy: number)
            }
        } else {
            for reference in file.references {
                visit(reference.number, reference.library, from: file)
                depths.note(reference.number, importedBy: number)
            }
        }
        depths.finish(number)
        if let library { libraries.append((StandardLibrary.priority(of: library), file)) } else { others.append(file) }
    }

    private func savedLibrary(_ number: Int) -> String? {
        if number < savedCount { return saved?.file(number).library }
        return number - savedCount < looseLibraries.count ? looseLibraries[number - savedCount] : nil
    }
}
