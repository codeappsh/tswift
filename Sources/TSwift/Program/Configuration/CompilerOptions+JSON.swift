/// Options from a configuration file.
extension CompilerOptions {
    /// One option as it was written.
    struct Setting {
        let member: ConfigurationFile.Member
        let file: ConfigurationFile
        /// The folder that `${configDir}` stands for: that of the file the project was opened with.
        let projectFolder: String

        fileprivate func path(_ text: String) -> Text {
            let variable = "${configDir}"
            guard text.lowercased().hasPrefix(variable.lowercased()) else { return Text(Path.join(file.folder, text)) }
            return Text(Path.join(projectFolder, "./" + text.dropFirst(variable.count)))
        }
    }

    /// Sets an option, and tells what is wrong with it.
    func set(_ setting: Setting) -> Diagnostic? {
        let member = setting.member
        let value = ConfigurationFile.value(of: member.value)
        func problem(_ kind: String) -> Diagnostic {
            setting.file.diagnostic(.compiler_option_0_requires_a_value_of_type_1, [member.name, kind], at: member.value)
        }
        guard Self.properName(member.name) == member.name, let option = Self.option(member.name) else { return unknown(setting) }
        // This undoes what another file says.
        if value.isNull { return nil }
        switch option {
        case .flag(let path):
            guard let flag = value.bool else { return problem("boolean") }
            self[keyPath: path] = flag ? .true : .false
        case .text(let path):
            guard let text = value.string else { return problem("string") }
            self[keyPath: path] = Text(text)
        case .path(let path):
            guard let text = value.string else { return problem("string") }
            self[keyPath: path] = setting.path(text)
        case .number(let path):
            guard case .number(let number) = value else { return problem("number") }
            self[keyPath: path] = Int(number)
        case .list(let path):
            guard let items = value.array else { return problem("Array") }
            // Empty texts only mean something for suffixes.
            let texts = items.compactMap(\.string).filter { !$0.isEmpty || member.name == "moduleSuffixes" }.map { Text($0) }
            self[keyPath: path] = memory.use { Slice(texts) }
            if member.name == "lib" { return setLibraries(setting) }
        case .paths(let path):
            guard let items = value.array else { return problem("Array") }
            self[keyPath: path] = memory.use { Slice(items.compactMap(\.string).map(setting.path)) }
        case .mapping:
            guard let members = value.members else { return problem("object") }
            paths = PathMapping(entries: members.compactMap { entry in
                entry.value.array.map { (entry.name, $0.compactMap(\.string).map { $0.hasPrefix("${") ? setting.path($0).string : $0 }) }
            })
            pathsBasePath = Text(setting.file.folder)
        case .choice(let choices):
            guard let text = value.string else { return problem("string") }
            guard let choice = choices.first(where: { $0.name == text.lowercased() }) else { return invalid(setting, choices.map(\.name)) }
            choice.set(self)
        case .unused(let kind):
            let fits = switch kind {
            case "boolean": value.bool != nil
            case "list": value.array != nil
            default: value.string != nil
            }
            return fits ? nil : problem(kind == "list" ? "Array" : kind == "enum" ? "string" : kind)
        }
        return nil
    }

    private func unknown(_ setting: Setting) -> Diagnostic {
        let name = setting.member.name
        let proper = Self.properName(name) ?? spellingSuggestion(for: name, among: Self.allNames.sorted())
        guard let proper else { return setting.file.diagnostic(.unknown_compiler_option_0, [name], at: setting.member.nameNode) }
        return setting.file.diagnostic(.unknown_compiler_option_0_Did_you_mean_1, [name, proper], at: setting.member.nameNode)
    }

    private static let outdated: [String: Set<String>] = [
        "module": ["amd", "system", "umd", "none"], "target": ["es5"], "moduleResolution": ["classic", "node", "node10"],
    ]

    private func invalid(_ setting: Setting, _ names: [String], at node: Node? = nil) -> Diagnostic {
        let name = setting.member.name
        let current = names.filter { Self.outdated[name]?.contains($0) != true }
        return setting.file.diagnostic(.argument_for_0_option_must_be_Colon_1, ["--\(name)", "'" + current.joined(separator: "', '") + "'"],
                                       at: node ?? setting.member.value)
    }

    private func setLibraries(_ setting: Setting) -> Diagnostic? {
        hasLib = true
        let wrong = ConfigurationFile.elements(of: setting.member.value).first { $0.kind != .stringLiteral || StandardLibrary.fileName(for: $0.text.string) == nil }
        return wrong.map { invalid(setting, StandardLibrary.names, at: $0) }
    }
}
