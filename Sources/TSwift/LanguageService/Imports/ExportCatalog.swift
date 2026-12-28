import Darwin

/// Knows what the project's own files and its packages export, so that names can be suggested before they are imported.
///
/// Finding out takes a while in large projects, so it happens in the background, first for all of the project and later
/// for what is missing. Apart from that work, it is only used by one thread at a time.
final class ExportCatalog: @unchecked Sendable {
    /// What can be imported in a file, as far as it is known.
    struct Selection {
        var indexes: [ExportIndex]
        var packages: [PackageExports]
        /// Whether nothing is missing because it is still being looked for.
        var isComplete: Bool
    }

    private let fileSystem: any FileSystem
    private let directory: String
    private var mutex = pthread_mutex_t()
    private var changed = pthread_cond_t()
    // Guarded by the mutex.
    /// By file. Nothing until the first round is over.
    private var project: PathMap<[ModuleExport]>?
    private var packages: [PackagePlace: PackageExports] = [:]
    private var pending: Set<PackagePlace> = []
    private var isStopped = false

    /// Files with other text than when they were read.
    private var editedFiles: Set<PathKey> = []
    private var editedPackageFiles: Set<PathKey> = []
    /// All exports of the project, until one of them changes.
    private var projectIndex: ExportIndex?
    private var used: UsedPackages?
    private var scopes: [String: PackageScope] = [:]
    /// The paths that the file asked for last uses for others.
    private var paths: (file: PathKey, cache: ImportPathCache)?

    init(_ fileSystem: any FileSystem, directory: String) {
        (self.fileSystem, self.directory) = (fileSystem, directory)
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&changed, nil)
    }

    deinit {
        pthread_cond_destroy(&changed)
        pthread_mutex_destroy(&mutex)
    }

    // MARK: Following the project

    /// Starts to read all of the project. `memories` has to stay for as long as the program is in use.
    func start(_ program: Program, holding memories: [ProgramMemory]) {
        let files = Self.ownFiles(of: program)
        let scope = Set(files.map(\.metaData.packageJsonDirectory)).map(\.string).sorted()
        let places = Set(scope.flatMap { self.scope(of: $0.isEmpty ? directory : $0, program).places })
        pending = places
        WorkerThreads.runInBackground { [self] in
            defer { withExtendedLifetime(memories) {} }
            let exports = ExportGathering.run(files.map { ExportGathering.Request(file: $0) }, program, threads: Self.threads)
            let byFile = Dictionary(zip(files.map { PathKey($0.path) }, exports)) { first, _ in first }
            locked { project = byFile }
            read(Array(places))
        }
    }

    /// The work is not worth finishing.
    func stop() {
        locked {
            isStopped = true
            pthread_cond_broadcast(&changed)
        }
    }

    func fileChanged(_ path: String) {
        editedFiles.insert(PathKey(path))
        editedPackageFiles.insert(PathKey(path))
    }

    /// Files came or went, or refer to other files than before.
    func programChanged() { (used, scopes, paths) = (nil, [:], nil) }

    /// Waits until nothing is being looked for.
    func wait() { locked { while !isStopped, project == nil || !pending.isEmpty { pthread_cond_wait(&changed, &mutex) } } }

    // MARK: Asking

    /// Runs inside of the checker.
    func selection(for file: ProgramFile, _ program: Program, _ checker: Checker) -> Selection {
        let places = scope(of: Path.directory(of: file.path), program).places
        readEditedPackages(except: file)
        let (packages, isComplete) = known(places)
        guard updateProject(except: file, program, checker) else { return Selection(indexes: [], packages: packages, isComplete: false) }
        return Selection(indexes: [ownIndex] + packages.map(\.index), packages: packages, isComplete: isComplete)
    }

    func paths(from file: ProgramFile) -> ImportPathCache {
        let key = PathKey(file.path)
        if let paths, paths.file == key { return paths.cache }
        let cache = ImportPathCache()
        paths = (key, cache)
        return cache
    }

    private var ownIndex: ExportIndex {
        if let projectIndex { return projectIndex }
        let files = locked { project ?? [:] }
        let index = ExportIndex(files.sorted { $0.key.path < $1.key.path }.flatMap(\.value))
        projectIndex = index
        return index
    }

    private func scope(of folder: String, _ program: Program) -> PackageScope {
        if let known = scopes[folder] { return known }
        let used = used ?? UsedPackages(program)
        self.used = used
        let scope = PackageScope(folder: folder, used, program.resolver)
        scopes[folder] = scope
        return scope
    }

    // MARK: The project's own files

    private static func ownFiles(of program: Program) -> [ProgramFile] {
        let links = program.linkedFolders
        return program.files.filter { file in
            if file.isLibrary || Path.isInPackages(file.path) { return false }
            // Files of other projects are imported by the name of their package if there is a link to them.
            return Path.contains(program.resolver.directory, file.path) || !links.isInPackage(file.path)
        }
    }

    /// Reads files again that were edited, apart from the one that is being edited now: it does not import from itself.
    /// False if the first round is not over.
    private func updateProject(except current: ProgramFile, _ program: Program, _ checker: Checker) -> Bool {
        guard var known = locked({ project }) else { return false }
        var isDifferent = false
        func read(_ path: PathKey, _ file: ProgramFile) {
            let exports = ExportReader.exports(of: file, program, checker)
            if known[path]?.elementsEqual(exports, by: { $0.isSame(as: $1) }) == true { return }
            known[path] = exports
            isDifferent = true
        }
        if used == nil || !editedFiles.subtracting([PathKey(current.path)]).isEmpty {
            let files = Self.ownFiles(of: program)
            let paths = Set(files.map { PathKey($0.path) })
            for path in known.keys where !paths.contains(path) { (known[path], isDifferent) = (nil, true) }
            for file in files {
                let path = PathKey(file.path)
                if known[path] == nil || editedFiles.contains(path) && file !== current { read(path, file) }
            }
            if isDifferent {
                for file in files where known[file.path]?.contains(where: \.dependsOnOthers) == true { read(PathKey(file.path), file) }
            }
            editedFiles.formIntersection([PathKey(current.path)])
        }
        if isDifferent {
            projectIndex = nil
            locked { project = known }
        }
        return true
    }

    // MARK: Packages

    private func known(_ places: [PackagePlace]) -> (packages: [PackageExports], isComplete: Bool) {
        locked {
            let missing = places.filter { packages[$0] == nil && !pending.contains($0) }
            if !missing.isEmpty { readInBackground(missing) }
            return (places.compactMap { packages[$0] }, !places.contains(where: pending.contains))
        }
    }

    /// Packages of the same repository can be edited too. What they had before counts until they are read again.
    private func readEditedPackages(except current: ProgramFile) {
        let edited = editedPackageFiles.subtracting([PathKey(current.path)])
        if edited.isEmpty { return }
        editedPackageFiles.subtract(edited)
        locked {
            let places = packages.filter { place, exports in
                !pending.contains(place) && edited.contains { exports.entryPoints[$0] != nil }
            }
            if !places.isEmpty { readInBackground(Array(places.keys)) }
        }
    }

    /// With the mutex held.
    private func readInBackground(_ places: [PackagePlace]) {
        pending.formUnion(places)
        WorkerThreads.runInBackground { [self] in read(places) }
    }

    private func read(_ places: [PackagePlace]) {
        if locked({ isStopped }) { return }
        let found = places.isEmpty ? [] : PackageExports.read(places, fileSystem, directory: directory, threads: Self.threads)
        locked {
            for (place, exports) in zip(places, found) { packages[place] = exports }
            pending.subtract(places)
            pthread_cond_broadcast(&changed)
        }
    }

    /// The editor and the user's typing come first.
    private static let threads = max(1, WorkerThreads.coreCount / 2)

    private func locked<Value>(_ body: () -> Value) -> Value {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        return body()
    }
}
