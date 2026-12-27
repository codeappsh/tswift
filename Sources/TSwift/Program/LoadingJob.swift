import Darwin

/// The files of a program on their way from disk to tree. A few threads read while the others parse and bind
/// what is ready, and look up what it refers to.
final class LoadingJob: @unchecked Sendable {
    private static let readerLimit = 4

    private let loader: ProgramLoader
    private let resolver: ModuleResolver
    private let memory: ProgramMemory

    private var mutex = pthread_mutex_t()
    private var changed = pthread_cond_t()
    // Guarded by the mutex.
    private var known: Set<String> = []
    private var unread: [ProgramFile.Reference] = []
    private var unparsed: [(reference: ProgramFile.Reference, text: SourceText)] = []
    private var readers = 0
    private var parsers = 0
    private var waiting = 0
    private(set) var files: [String: ProgramFile] = [:]

    init(_ loader: ProgramLoader, _ resolver: ModuleResolver, _ memory: ProgramMemory) {
        self.loader = loader
        self.resolver = resolver
        self.memory = memory
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&changed, nil)
    }

    deinit {
        pthread_mutex_destroy(&mutex)
        pthread_cond_destroy(&changed)
    }

    private enum Step {
        case read(ProgramFile.Reference)
        case parse(ProgramFile.Reference, SourceText)
        case stop
    }

    /// The work of one thread, until there is nothing left to load.
    func run() {
        let cache = TextCache()
        defer { cache.deallocate() }
        while true {
            switch next() {
            case .read(let reference): read(reference)
            case .parse(let reference, let text): finish(reference, load(reference, text, cache))
            case .stop: return
            }
        }
    }

    func add(_ references: [ProgramFile.Reference]) {
        pthread_mutex_lock(&mutex)
        for reference in references where known.insert(reference.path).inserted { unread.append(reference) }
        unlockAndWake()
    }

    private func unlockAndWake() {
        let wake = waiting > 0
        pthread_mutex_unlock(&mutex)
        if wake { pthread_cond_broadcast(&changed) }
    }

    private func next() -> Step {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        while true {
            if readers < Self.readerLimit, let reference = unread.popLast() {
                readers += 1
                return .read(reference)
            }
            if let file = unparsed.popLast() {
                parsers += 1
                return .parse(file.reference, file.text)
            }
            // A file that is being parsed may still bring in others.
            if unread.isEmpty, readers == 0, parsers == 0 {
                pthread_cond_broadcast(&changed)
                return .stop
            }
            waiting += 1
            pthread_cond_wait(&changed, &mutex)
            waiting -= 1
        }
    }

    private func read(_ reference: ProgramFile.Reference) {
        let isCached = reference.library != nil && !reference.isReplaced && loader.libraryCache?[reference.path] != nil
        let text = isCached ? SourceText("") : loader.fileSystem.read(reference.path)
        pthread_mutex_lock(&mutex)
        if let text { unparsed.append((reference, text)) }
        readers -= 1
        unlockAndWake()
    }

    private func finish(_ reference: ProgramFile.Reference, _ file: ProgramFile) {
        pthread_mutex_lock(&mutex)
        files[reference.path] = file
        parsers -= 1
        for other in file.references where known.insert(other.path).inserted { unread.append(other) }
        unlockAndWake()
    }

    // MARK: One file

    private func load(_ reference: ProgramFile.Reference, _ text: SourceText, _ cache: TextCache) -> ProgramFile {
        let isLibrary = reference.library != nil
        // Library files are all scripts.
        let metaData = isLibrary && !reference.isReplaced ? SourceFileMetaData(impliedNodeFormat: .commonJS) : metaData(of: reference.path)
        let source = isLibrary && !reference.isReplaced ? library(reference.path, text, cache) : parse(reference.path, text, metaData, cache)
        let file = ProgramFile(source, metaData: metaData, isLibrary: isLibrary)
        var finder = ReferenceFinder(file: file, loader: loader, resolver: resolver, memory: memory)
        finder.find()
        return file
    }

    private func library(_ path: String, _ text: SourceText, _ cache: TextCache) -> SourceFile {
        guard let shared = loader.libraryCache else { return parse(path, text, SourceFileMetaData(), cache) }
        return shared[path] ?? shared.add(parse(path, text, SourceFileMetaData(), cache), at: path)
    }

    private func parse(_ path: String, _ text: SourceText, _ metaData: SourceFileMetaData, _ cache: TextCache) -> SourceFile {
        let format = ModuleFormat(options: loader.options, fileName: Text(path), metaData: metaData)
        let options = ParseOptions(fileName: path, jsxMakesModule: format.jsxMakesModule, isAlwaysModule: format.isAlwaysModule)
        let file = SourceFile.parse(text, options: options, scriptKind: ParseOptions.scriptKind(of: path), cache: cache)
        Binder.bind(file, cache: cache)
        FileTable.add(file)
        return file
    }

    private func metaData(of path: String) -> SourceFileMetaData {
        let name = Text(path)
        let scope = resolver.packageScope(of: path)
        let resolution = loader.options.getModuleResolutionKind()
        let saysItself = name.hasExtension(among: [FileExtension.mts, FileExtension.cts, FileExtension.mjs, FileExtension.cjs])
        let counts = !saysItself && resolution >= .node16 && resolution <= .nodeNext || path.contains("/node_modules/")
        let type = counts ? Text(scope?.type ?? "") : .none
        return SourceFileMetaData(packageJsonType: type, packageJsonDirectory: Text(scope?.directory ?? ""),
                                  impliedNodeFormat: ModuleFormat.implied(by: name, packageType: type))
    }
}
