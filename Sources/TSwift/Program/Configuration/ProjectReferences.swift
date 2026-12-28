/// The projects that a project refers to, directly or through others.
///
/// Their files are not part of the program. The declarations that were built from them stand for them.
final class ProjectReferences: Sendable {
    struct Project: @unchecked Sendable {
        let options: CompilerOptions
        /// Finds modules the way that the project's own options say.
        let resolver: ModuleResolver
    }

    /// Where something is that has to do with a file, and the number of the project that the file is in.
    private struct Counterpart { let path: String, project: Int }

    /// Problems with the references themselves.
    let diagnostics: [Diagnostic]
    /// The configuration files of the projects and what those build on, even if they are not there.
    let configurationPaths: [String]
    private let projects: [Project]
    /// By the path of a source file, what is built from it.
    private let outputs: PathMap<Counterpart>
    /// By the path of what is built, its source.
    private let sources: PathMap<Counterpart>

    private init(_ reader: Reader) {
        (projects, outputs, sources) = (reader.projects, reader.outputs, reader.sources)
        (diagnostics, configurationPaths) = (reader.diagnostics, reader.configurationPaths)
    }

    /// The file with declarations that stands for a source file. Nothing for files of the project itself.
    func output(of path: String) -> String? { outputs[path]?.path }

    /// Where the file was built from, and the project it belongs to.
    func origin(of path: String) -> (source: String, project: Project)? {
        sources[path].map { ($0.path, projects[$0.project]) }
    }
}

extension ProjectReferences {
    /// Nothing if the project refers to no other.
    static func read(for configuration: Configuration, _ fileSystem: any FileSystem, threads: Int = WorkerThreads.coreCount) -> ProjectReferences? {
        if configuration.references.isEmpty { return nil }
        var reader = Reader(fileSystem: fileSystem, threads: threads, seen: [PathKey(configuration.file.path)])
        reader.follow(configuration)
        return ProjectReferences(reader)
    }

    private struct Reader {
        let fileSystem: any FileSystem
        let threads: Int
        var seen: Set<PathKey>
        var projects: [Project] = []
        var outputs: PathMap<Counterpart> = [:]
        var sources: PathMap<Counterpart> = [:]
        var diagnostics: [Diagnostic] = []
        var configurationPaths: [String] = []

        /// Where several projects have a file, the one that is found last counts.
        mutating func follow(_ parent: Configuration) {
            for reference in parent.references {
                let path = reference.path.hasSuffix(".json") ? reference.path : Path.join(reference.path, "tsconfig.json")
                guard seen.insert(PathKey(path)).inserted else { continue }
                guard let project = ConfigurationReader.read(path, fileSystem, threads: threads) else {
                    diagnostics.append(parent.file.diagnostic(.file_0_not_found, [reference.path], at: reference.node))
                    configurationPaths.append(path)
                    continue
                }
                if !parent.fileNames.isEmpty { check(project.options, reference, parent) }
                configurationPaths += project.file.allPaths
                add(project)
                follow(project)
            }
        }

        private mutating func check(_ options: CompilerOptions, _ reference: Configuration.Reference, _ parent: Configuration) {
            if !options.composite.isTrue {
                diagnostics.append(parent.file.diagnostic(.referenced_project_0_must_have_setting_composite_Colon_true, [reference.path], at: reference.node))
            }
            if options.noEmit.isTrue {
                diagnostics.append(parent.file.diagnostic(.referenced_project_0_may_not_disable_emit, [reference.path], at: reference.node))
            }
        }

        private mutating func add(_ project: Configuration) {
            let resolver = ModuleResolver(options: project.options, fileSystem: fileSystem, directory: project.file.folder)
            for source in project.fileNames {
                guard let output = DeclarationOutput.path(for: source, project) else { continue }
                outputs[source] = Counterpart(path: output, project: projects.count)
                sources[output] = Counterpart(path: source, project: projects.count)
            }
            projects.append(Project(options: project.options, resolver: resolver))
        }
    }
}

/// Where the declarations of a source file are written to.
private enum DeclarationOutput {
    static func path(for source: String, _ project: Configuration) -> String? {
        if Text(source).isDeclarationFile { return nil }
        let endings = [(".tsx", ".d.ts"), (".mts", ".d.mts"), (".cts", ".d.cts"), (".ts", ".d.ts"),
                       (".jsx", ".d.ts"), (".mjs", ".d.mts"), (".cjs", ".d.cts"), (".js", ".d.ts")]
        guard let ending = endings.first(where: { source.hasSuffix($0.0) }) else { return nil }
        return String(placed(source, project).dropLast(ending.0.count)) + ending.1
    }

    private static func placed(_ source: String, _ project: Configuration) -> String {
        let options = project.options
        let folder = options.declarationDir.isEmpty ? options.outDir : options.declarationDir
        let root = options.rootDir.isEmpty ? project.file.folder : options.rootDir.string
        if folder.isEmpty { return source }
        return Path.join(folder.string, Path.route(to: source, from: root))
    }
}
