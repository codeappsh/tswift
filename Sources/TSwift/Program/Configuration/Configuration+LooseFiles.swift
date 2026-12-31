extension Configuration {
    /// For files that none covers: what new projects mostly use, with JavaScript as in a `jsconfig.json`, and no files of its own.
    static func forLooseFiles(in folder: String) -> Configuration {
        let text = """
            {"compilerOptions":{"module":"esnext","moduleResolution":"bundler","target":"esnext","jsx":"react-jsx","types":["*"]},"files":[]}
            """
        return ConfigurationReader.read(SourceText(text), at: Path.join(folder, "jsconfig.json"), DiskFileSystem())
    }
}
