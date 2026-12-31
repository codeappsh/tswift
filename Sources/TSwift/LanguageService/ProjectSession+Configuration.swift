extension ProjectSession {
    /// The configuration file that a file belongs to: the nearest one above it, or the project that one refers to if only
    /// that has the file. Nothing if there is none, or if it leaves out JavaScript and the file is that. Looks through folders, so not on the main thread.
    public static func configuration(for path: String) -> String? {
        let files = DiskFileSystem()
        guard let nearest = nearestConfiguration(above: path, files) else { return nil }
        guard let configuration = ConfigurationReader.read(nearest, files) else { return nearest }
        var seen: Set<String> = [nearest]
        if !configuration.references.isEmpty, let found = project(with: PathKey(path), in: configuration, files, &seen) { return found }
        return isJavaScript(path) && !configuration.options.getAllowJS() ? nil : nearest
    }

    private static func isJavaScript(_ path: String) -> Bool { [".js", ".jsx", ".mjs", ".cjs"].contains { path.hasSuffix($0) } }

    private static func nearestConfiguration(above path: String, _ files: DiskFileSystem) -> String? {
        var folder = path
        while let slash = folder.lastIndex(of: "/"), slash > folder.startIndex {
            folder = String(folder[..<slash])
            for name in ["tsconfig.json", "jsconfig.json"] where files.fileExists("\(folder)/\(name)") { return "\(folder)/\(name)" }
        }
        return nil
    }

    private static func project(with file: PathKey, in configuration: Configuration, _ files: DiskFileSystem, _ seen: inout Set<String>) -> String? {
        if configuration.fileNames.contains(where: { PathKey($0) == file }) { return configuration.file.path }
        for reference in configuration.references {
            let path = reference.path.hasSuffix(".json") ? reference.path : Path.join(reference.path, "tsconfig.json")
            guard seen.insert(path).inserted, let next = ConfigurationReader.read(path, files) else { continue }
            if let found = project(with: file, in: next, files, &seen) { return found }
        }
        return nil
    }
}
