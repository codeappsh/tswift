/// Reads a `tsconfig.json` and those it extends.
struct ConfigurationReader {
    private let fileSystem: any FileSystem
    private let root: ConfigurationFile
    private let threads: Int
    private var diagnostics: [Diagnostic] = []

    /// A path or a pattern: as seen from the root of the disk, and as somebody wrote it.
    private struct Pattern {
        let path: String
        let text: String
    }

    /// What a file says once everything it extends has been taken in.
    private struct Contents {
        /// In the order they were first set. Later files replace what earlier ones say.
        var settings: [(name: String, file: ConfigurationFile, member: ConfigurationFile.Member)] = []
        var files: [Pattern]?
        var include: [Pattern]?
        var exclude: [Pattern]?

        mutating func merge(_ other: Contents) {
            for setting in other.settings {
                if let index = settings.firstIndex(where: { $0.name == setting.name }) { settings[index] = setting } else { settings.append(setting) }
            }
            files = other.files ?? files
            include = other.include ?? include
            exclude = other.exclude ?? exclude
        }
    }

    /// Nothing if the file cannot be read.
    static func read(_ path: String, _ fileSystem: any FileSystem, threads: Int = WorkerThreads.coreCount) -> Configuration? {
        fileSystem.read(path).map { read($0, at: path, fileSystem, threads: threads) }
    }

    /// The same for a text that doesn't have to be on disk.
    static func read(_ text: SourceText, at path: String, _ fileSystem: any FileSystem, threads: Int = WorkerThreads.coreCount) -> Configuration {
        var reader = ConfigurationReader(fileSystem: fileSystem, root: ConfigurationFile(text, at: path), threads: threads)
        return reader.read()
    }

    private init(fileSystem: any FileSystem, root: ConfigurationFile, threads: Int) {
        (self.fileSystem, self.root, self.threads) = (fileSystem, root, threads)
    }

    private mutating func read() -> Configuration {
        let contents = contents(of: root, extendedBy: [])
        let options = CompilerOptions()
        if Path.fileName(of: root.path) == "jsconfig.json" { setScriptDefaults(options) }
        for setting in contents.settings {
            let setting = CompilerOptions.Setting(member: setting.member, file: setting.file, projectFolder: root.folder)
            if let problem = options.set(setting) { diagnostics.append(problem) }
        }
        options.configFilePath = Text(root.path)
        options.configuration = root
        let names = fileNames(contents, options)
        return Configuration(file: root, options: options, fileNames: names, references: references(),
                             diagnostics: root.source.diagnostics + diagnostics)
    }

    private func setScriptDefaults(_ options: CompilerOptions) {
        options.allowJs = .true
        options.maxNodeModuleJsDepth = 2
        options.skipLibCheck = .true
        options.noEmit = .true
    }

    // MARK: One file

    private mutating func contents(of file: ConfigurationFile, extendedBy others: [String]) -> Contents {
        if others.contains(file.path) {
            let circle = (others + [file.path]).joined(separator: " -> ")
            diagnostics.append(file.diagnostic(.circularity_detected_while_resolving_configuration_Colon_0, [circle]))
            return Contents()
        }
        checkRoot(file)
        var contents = Contents()
        for path in extendedPaths(file) {
            guard let text = fileSystem.read(path) else {
                diagnostics.append(file.diagnostic(.cannot_read_file_0, [path]))
                continue
            }
            let base = ConfigurationFile(text, at: path)
            file.extended.append(base)
            contents.merge(self.contents(of: base, extendedBy: others + [file.path]))
        }
        var own = Contents()
        for member in optionMembers(file) {
            own.settings.append((member.name, file, member))
        }
        own.files = specifications("files", file)
        own.include = specifications("include", file)
        own.exclude = specifications("exclude", file)
        contents.merge(own)
        return contents
    }

    private mutating func optionMembers(_ file: ConfigurationFile) -> [ConfigurationFile.Member] {
        guard let options = file.member("compilerOptions")?.value else { return [] }
        if options.kind != .objectLiteralExpression, options.kind != .nullKeyword {
            let problem = Diagnostic(.compiler_option_0_requires_a_value_of_type_1, TextRange(options.pos, options.end), ["compilerOptions", "object"])
            problem.file = file.source.node.asSourceFile
            diagnostics.append(problem)
        }
        return ConfigurationFile.members(of: options)
    }

    private mutating func checkRoot(_ file: ConfigurationFile) {
        let node = file.rootObject
        if node.exists, node.kind != .objectLiteralExpression {
            let name = Path.fileName(of: file.path) == "jsconfig.json" ? "jsconfig.json" : "tsconfig.json"
            diagnostics.append(file.diagnostic(.the_root_value_of_a_0_file_must_be_an_object, [name], at: node))
        }
        // Options are easily written one level too high.
        if file.member("compilerOptions") == nil,
           let stray = ConfigurationFile.members(of: file.rootObject).first(where: { CompilerOptions.properName($0.name) == $0.name }) {
            diagnostics.append(file.diagnostic(.x_0_should_be_set_inside_the_compilerOptions_object_of_the_config_json_file, [stray.name], at: stray.nameNode))
        }
    }

    /// Paths and patterns from a list.
    private mutating func specifications(_ name: String, _ file: ConfigurationFile) -> [Pattern]? {
        guard let member = file.member(name), member.value.kind != .nullKeyword else { return nil }
        guard member.value.kind == .arrayLiteralExpression else {
            diagnostics.append(file.diagnostic(.compiler_option_0_requires_a_value_of_type_1, [name, "Array"], at: member.value))
            return nil
        }
        var result: [Pattern] = []
        for element in ConfigurationFile.elements(of: member.value) {
            guard element.kind == .stringLiteral else {
                diagnostics.append(file.diagnostic(.compiler_option_0_requires_a_value_of_type_1, [name, "string"], at: element))
                continue
            }
            let text = element.text.string
            if name != "files", let problem = Self.problem(with: text, isInclude: name == "include") {
                diagnostics.append(file.diagnostic(problem, [text], at: element))
                continue
            }
            let variable = "${configDir}"
            let isFromProject = text.lowercased().hasPrefix(variable.lowercased())
            let path = isFromProject ? Path.join(root.folder, "./" + text.dropFirst(variable.count)) : Path.join(file.folder, text)
            let isElsewhere = file.folder != root.folder && !isFromProject && !Path.isAbsolute(text)
            result.append(Pattern(path: path, text: isElsewhere ? Path.route(to: file.folder, from: root.folder) + "/" + text : text))
        }
        return result
    }

    private static func problem(with pattern: String, isInclude: Bool) -> Message? {
        let names = pattern.split(separator: "/")
        if isInclude, names.last == "**" { return .file_specification_cannot_end_in_a_recursive_directory_wildcard_Asterisk_Asterisk_Colon_0 }
        if let wildcard = names.firstIndex(of: "**"), names[wildcard...].contains("..") {
            return .file_specification_cannot_contain_a_parent_directory_that_appears_after_a_recursive_directory_wildcard_Asterisk_Asterisk_Colon_0
        }
        return nil
    }

    // MARK: Other files

    private mutating func extendedPaths(_ file: ConfigurationFile) -> [String] {
        guard let member = file.member("extends") else { return [] }
        let isList = member.value.kind == .arrayLiteralExpression
        return (isList ? ConfigurationFile.elements(of: member.value) : [member.value]).compactMap { node in
            guard node.kind == .stringLiteral else {
                diagnostics.append(file.diagnostic(.compiler_option_0_requires_a_value_of_type_1, ["extends", isList ? "string" : "string or Array"], at: node))
                return nil
            }
            let name = node.text.string
            if let path = extendedPath(name, from: file) { return path }
            diagnostics.append(name.isEmpty ? file.diagnostic(.compiler_option_0_cannot_be_given_an_empty_string, ["extends"], at: node)
                : file.diagnostic(.file_0_not_found, [name], at: node))
            return nil
        }
    }

    private func extendedPath(_ name: String, from file: ConfigurationFile) -> String? {
        if name.hasPrefix("/") || name.hasPrefix("./") || name.hasPrefix("../") {
            let path = Path.join(file.folder, name)
            if fileSystem.fileExists(path) || path.hasSuffix(".json") { return path }
            return fileSystem.fileExists(path + ".json") ? path + ".json" : nil
        }
        // Anything else is a package.
        let options = CompilerOptions()
        options.moduleResolution = .nodeNext
        let resolver = ModuleResolver(options: options, fileSystem: fileSystem, directory: file.folder)
        var search = ModuleSearch(name, in: file.folder, mode: .commonJS, forTypes: false, resolver)
        search.kinds = .json
        search.isForConfiguration = true
        let found = search.findModule()
        return found.isResolved ? found.fileName.string : nil
    }

    // MARK: Files

    private mutating func fileNames(_ contents: Contents, _ options: CompilerOptions) -> [String] {
        let hasReferences = !ConfigurationFile.elements(of: root.member("references")?.value ?? .none).isEmpty
        if contents.files?.isEmpty == true, !hasReferences, root.member("extends") == nil {
            diagnostics.append(root.diagnostic(.the_files_list_in_config_file_0_is_empty, [root.path], at: root.member("files")?.value ?? .none))
        }
        let include = contents.include ?? (contents.files == nil ? [Pattern(path: "**/*", text: "**/*")] : [])
        let exclude = contents.exclude ?? [options.outDir, options.declarationDir].filter { !$0.isEmpty }
            .map { Pattern(path: $0.string, text: $0.string) }
        var seen: Set<String> = []
        var names = (contents.files ?? []).map(\.path).filter { seen.insert($0).inserted }
        if !include.isEmpty {
            names += FileFinder(fileSystem: fileSystem, directory: root.folder, options: options, include: include.map(\.path),
                                exclude: exclude.map(\.path), threads: threads).find(except: seen)
        }
        if names.isEmpty, contents.files == nil, root.member("references") == nil {
            func list(_ patterns: [Pattern]) -> String { "[" + patterns.map { "\"\($0.text)\"" }.joined(separator: ",") + "]" }
            diagnostics.append(root.diagnostic(.no_inputs_were_found_in_config_file_0_Specified_include_paths_were_1_and_exclude_paths_were_2,
                                               [root.path, list(include), list(exclude)]))
        }
        return names
    }

    private mutating func references() -> [Configuration.Reference] {
        ConfigurationFile.elements(of: root.member("references")?.value ?? .none).compactMap { node in
            guard let path = root.member("path", of: node) else {
                diagnostics.append(root.diagnostic(.compiler_option_0_requires_a_value_of_type_1, ["reference.path", "string"], at: node))
                return nil
            }
            guard path.value.kind == .stringLiteral, !path.value.text.isEmpty else {
                let isEmpty = path.value.kind == .stringLiteral
                diagnostics.append(isEmpty ? root.diagnostic(.compiler_option_0_cannot_be_given_an_empty_string, ["reference.path"], at: path.value)
                    : root.diagnostic(.compiler_option_0_requires_a_value_of_type_1, ["reference.path", "string"], at: path.value))
                return nil
            }
            let isCircular = root.member("circular", of: node)?.value.kind == .trueKeyword
            return Configuration.Reference(path: Path.join(root.folder, path.value.text.string), isCircular: isCircular, node: node)
        }
    }
}
