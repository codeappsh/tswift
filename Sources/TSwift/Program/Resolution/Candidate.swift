extension ModuleSearch {
    /// A place to look at.
    struct Candidate {
        /// Without a slash at the end.
        var path: String
        /// Whether it was written as a folder, so that no file will do.
        var isDirectory = false

        init(path: String) { self.path = path }

        init(_ path: String, in directory: String) {
            self.path = Path.join(directory, path)
            isDirectory = path.hasSuffix("/")
        }

        /// For a name in an import. In Node, `.` and `..` always mean a folder.
        init(relative name: String, in directory: String) {
            self.init(name, in: directory)
            let last = name.lastIndex { $0 == "/" || $0 == "\\" }.map { name[name.index(after: $0)...] } ?? name[...]
            isDirectory = last.isEmpty || last == "." || last == ".." || path == "/"
        }
    }
}
