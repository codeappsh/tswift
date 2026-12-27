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
            let last = name.utf8.lastIndex { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "\\") }.map { name[name.utf8.index(after: $0)...] } ?? name[...]
            isDirectory = last.isEmpty || last == "." || last == ".." || path == "/"
        }
    }
}
