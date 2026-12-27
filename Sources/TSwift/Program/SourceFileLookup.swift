/// Finds the file for a path that was written by hand, which may leave out the extension.
struct SourceFileLookup {
    struct Problem: Error {
        let message: Message
        let arguments: [String]
    }

    let options: CompilerOptions
    let fileSystem: any FileSystem

    /// The extensions of the files that a program can have.
    var supported: [[Text]] {
        let typeScript = [[FileExtension.ts, FileExtension.tsx, FileExtension.dts], [FileExtension.cts, FileExtension.dcts],
                          [FileExtension.mts, FileExtension.dmts]]
        guard options.getAllowJS() else { return typeScript }
        return [[FileExtension.ts, FileExtension.tsx, FileExtension.dts, FileExtension.js, FileExtension.jsx],
                [FileExtension.cts, FileExtension.dcts, FileExtension.cjs], [FileExtension.mts, FileExtension.dmts, FileExtension.mjs]]
    }

    private var supportedList: String { "'" + supported.joined().map(\.string).joined(separator: "', '") + "'" }

    func isSupported(_ path: String) -> Bool {
        let path = Text(path)
        return supported.joined().contains { path.hasExtension($0) } || options.getResolveJsonModule() && path.hasExtension(FileExtension.json)
    }

    /// `name` is how the path was written.
    func find(_ path: String, named name: String) -> Result<String, Problem> {
        if Path.isOnNetwork(Path.isAbsolute(name) || name.hasPrefix("\\") ? name : path) {
            return .failure(Problem(message: .network_path_0_is_not_supported, arguments: [name.replacing("\\", with: "/")]))
        }
        if Path.hasExtension(path) {
            if options.allowNonTsExtensions.isTrue || isSupported(path) {
                return fileSystem.fileExists(path) ? .success(path) : .failure(Problem(message: .file_0_not_found, arguments: [name]))
            }
            if Text(path).hasExtension(among: [FileExtension.js, FileExtension.jsx, FileExtension.mjs, FileExtension.cjs]) {
                return .failure(Problem(message: .file_0_is_a_JavaScript_file_Did_you_mean_to_enable_the_allowJs_option, arguments: [name]))
            }
            return .failure(Problem(message: .file_0_has_an_unsupported_extension_The_only_supported_extensions_are_1, arguments: [name, supportedList]))
        }
        if options.allowNonTsExtensions.isTrue {
            return fileSystem.fileExists(path) ? .success(path) : .failure(Problem(message: .file_0_not_found, arguments: [name]))
        }
        for fileExtension in supported[0] where fileSystem.fileExists(path + fileExtension.string) {
            return .success(path + fileExtension.string)
        }
        return .failure(Problem(message: .could_not_resolve_the_path_0_with_the_extensions_Colon_1, arguments: [name, supportedList]))
    }
}
