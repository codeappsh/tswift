/// What a package offers to import. Shared by all folders from which it can be reached.
final class PackageExports: Sendable {
    let index: ExportIndex
    /// By which names each file can be imported.
    let entryPoints: PathMap<[PackageEntryPoint]>

    static let none = PackageExports([], [])

    private init(_ exports: [ModuleExport], _ entryPoints: [PackageEntryPoint]) {
        index = ExportIndex(exports)
        self.entryPoints = Dictionary(grouping: entryPoints) { PathKey($0.path) }
    }

    /// Reads packages in a program of their own, which holds nothing but their files and what those refer to. It is gone when
    /// this is done.
    static func read(_ places: [PackagePlace], _ fileSystem: any FileSystem, directory: String, threads: Int) -> [PackageExports] {
        var options = CompilerOptions()
        options.noLib = .true
        options.noEmit = .true
        options.deduplicatePackages = .false
        let loader = ProgramLoader(options: options, fileSystem: fileSystem, directory: directory, libraryDirectory: directory, threads: threads)
        let resolver = ModuleResolver(options: options, fileSystem: fileSystem, directory: directory)
        let entryPoints = WorkerThreads.map(places.count, threads: threads) { entryPoints(of: places[$0], resolver) }
        let program = loader.load(Set(entryPoints.joined().map(\.path)).sorted())
        var requests: [ExportGathering.Request] = []
        var ranges: [Range<Int>] = []
        for (place, entryPoints) in zip(places, entryPoints) {
            let start = requests.count
            var seen: Set<PathKey> = []
            for entry in entryPoints where seen.insert(PathKey(entry.path)).inserted {
                if let file = program.file(at: entry.path) { requests.append(ExportGathering.Request(file: file, package: place.name)) }
            }
            ranges.append(start..<requests.count)
        }
        let exports = ExportGathering.run(requests, program, threads: threads)
        return zip(entryPoints, ranges).map { entryPoints, range in
            let modules = Set(range.filter { !exports[$0].isEmpty && requests[$0].file.source.isExternalModule }.map { requests[$0].file.path })
            return PackageExports(Array(exports[range].joined()), entryPoints.filter { modules.contains($0.path) })
        }
    }

    /// Types from `@types` only count if the package has none of its own.
    private static func entryPoints(of place: PackagePlace, _ resolver: ModuleResolver) -> [PackageEntryPoint] {
        if let folder = place.folder {
            let own = EntryPointFinder.find(in: folder, of: place.name, searchesFolder: place.searchesFolder, resolver)
            if !own.isEmpty { return own }
        }
        return place.typesFolder.map { EntryPointFinder.find(in: $0, of: place.name, searchesFolder: true, resolver) } ?? []
    }
}
