/// Which files of a program have to be checked, given what came out of checking it before.
///
/// Errors in a file depend on its own text, on all files it imports, directly or through others, and on those that
/// declare something for everybody. So after a change, these are checked again: the file itself and, if others
/// can see the change, all that import it. When a change could reach any file, all are checked.
struct CheckPlan {
    private let program: Program
    /// The earlier results by the number of the file. Nothing for new files, and for all if there are none to go by.
    private var old: [CheckedFile?]
    /// What is still right of them, and what was found out since. Files without have to be checked.
    private(set) var known: [CheckedFile?]
    /// What is known about the files themselves, checked or not, as it takes time to work out.
    private(set) var contents: [FileContents]
    /// Files with a change that others can see.
    private var changed: [Int] = []
    /// Files where others only see a change if a function now returns something else. Checking them tells.
    private(set) var undecided: [Int] = []
    /// How many files were checked to find that out.
    private(set) var decidedCount = 0
    private var hasOtherFiles = false

    init(_ program: Program, _ earlier: SavedChecks?) {
        self.program = program
        known = Array(repeating: nil, count: program.files.count)
        contents = known.map { _ in .unknown }
        old = known
        guard let earlier, let old = Self.match(program, earlier) else { return }
        let changedPaths = Set(earlier.broken.map { PathKey($0.path) })
        let references = FileReferences(program)
        self.old = old
        // Whether some files are in the program at all decides what is said about imports that lead nowhere.
        hasOtherFiles = earlier.files.count != program.files.count || old.contains { $0 == nil }

        for (number, file) in program.files.enumerated() {
            let before = old[number]?.contents
            let now = FileContents(of: file, references, before: before)
            contents[number] = now
            if before?.visible == now.visible, !file.isPartOfPackage || !changedPaths.contains(PathKey(file.path)) { continue }
            if !file.isPartOfPackage, let before, before.returned != nil, before.outline == now.outline {
                undecided.append(number)
            } else {
                changed.append(number)
            }
        }
        if undecided.isEmpty { decide() }
    }

    /// Adds what came out of checking the undecided files.
    mutating func decide(_ files: [Int: CheckedFile]) {
        for number in undecided {
            if let file = files[number] { contents[number] = file.contents }
            let returned = files[number]?.contents.returned
            if returned == nil || returned != old[number]?.contents.returned { changed.append(number) }
        }
        (undecided, decidedCount) = ([], files.count)
        decide()
        for (number, file) in files { known[number] = file }
        checkMissingDeclarations()
    }

    /// Nothing that was known can be relied on.
    mutating func forget() { (known, undecided, decidedCount) = (known.map { _ in nil }, [], 0) }

    private mutating func decide() {
        var affected: Set<Int> = []
        if !changed.isEmpty {
            let isAdding = changed.contains { program.files[$0].isPartOfPackage } || (program.files.lazy.map(\.augmented) + old.lazy.compactMap { $0?.augmented }).contains { !$0.isEmpty }
            affected = ImportGraph(program, withPackages: isAdding).affected(by: changed) { [program, old] in
                program.files[$0].augmented + (old[$0]?.augmented ?? [])
            }
            if affected.contains(where: { program.files[$0].isGlobal || old[$0]?.isGlobal == true }) { return }
        }
        for number in old.indices where !affected.contains(number) {
            guard let before = old[number], before.contents.own == contents[number].own else { continue }
            if hasOtherFiles && !before.errors.isEmpty { continue }
            known[number] = before
        }
        checkMissingDeclarations()
    }

    /// Declaration files are only looked at when there are no errors. If that is so for the first time, it takes all files.
    private mutating func checkMissingDeclarations() {
        if !program.options.getEmitDeclarations() || known.contains(where: { $0?.errors.isEmpty == false }) { return }
        for (number, file) in program.files.enumerated() where !file.isPartOfPackage && known[number]?.declarationErrors == nil {
            known[number] = nil
        }
    }

    /// The earlier result for each file. Nothing if there was a change that can matter to all of them.
    private static func match(_ program: Program, _ earlier: SavedChecks) -> [CheckedFile?]? {
        if earlier.files.isEmpty { return nil }
        let settings = Set(program.options.configuration?.allPaths ?? [])
        // The settings of a package can change what all of its files mean.
        let hasOtherSettings = earlier.broken.contains {
            settings.contains($0.path) || Path.isInPackages($0.path) && $0.path.hasSuffix("/package.json")
        }
        if hasOtherSettings { return nil }
        let numbers = program.numbers
        var old: [CheckedFile?] = Array(repeating: nil, count: program.files.count)
        var last = -1
        for file in earlier.files {
            guard let number = numbers[file.path], program.files[number].path == file.path else {
                if file.isGlobal || !file.augmented.isEmpty { return nil }
                continue
            }
            // Types are put in the order of the files that declare them.
            if number < last { return nil }
            last = number
            old[number] = file
        }
        let isNewForAll = program.files.indices.contains { old[$0] == nil && program.files[$0].isGlobal }
        return isNewForAll ? nil : old
    }
}
