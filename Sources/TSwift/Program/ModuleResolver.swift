/// Finds the files that module names refer to.
final class ModuleResolver: @unchecked Sendable {
    let options: CompilerOptions
    let fileSystem: any FileSystem

    init(options: CompilerOptions, fileSystem: any FileSystem) {
        self.options = options
        self.fileSystem = fileSystem
    }

    func resolveModule(_ name: String, from file: String, mode: ModuleKind) -> ResolvedModule? {
        guard name.hasPrefix("."), let slash = file.lastIndex(of: "/") else { return nil }
        let path = Path.join(String(file[..<slash]), name)
        for suffix in ["", ".ts", ".tsx", ".d.ts", "/index.ts", "/index.d.ts"] where fileSystem.fileExists(path + suffix) {
            if suffix.isEmpty, Text(path).knownExtension.isEmpty { continue }
            var module = ResolvedModule(fileName: Text(path + suffix))
            module.fileExtension = Text(path + suffix).knownExtension
            return module
        }
        return nil
    }

    func resolveTypeReference(_ name: String, from file: String, mode: ModuleKind) -> ResolvedModule? { nil }
    func automaticTypeNames(in directory: String) -> [String] { [] }

    /// The nearest `package.json` above a file.
    func packageScope(of file: String) -> PackageScope? { nil }
}

struct PackageScope {
    let directory: String
    let type: String?
}
