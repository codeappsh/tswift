extension OptionChecker {
    /// Checks that no output replaces an input or another output.
    mutating func checkOutputFiles() {
        if options.noEmit.isTrue || options.suppressOutputPathCheck.isTrue { return }
        let inputs = Set(outputs.inputs)
        var seen: Set<String> = []
        for output in outputs.emittedFiles.flatMap(outputs.outputs) + [outputs.buildInfo].compactMap({ $0 }) {
            if inputs.contains(output) {
                let diagnostic = add(
                    Diagnostic(.cannot_write_file_0_because_it_would_overwrite_input_file, TextRange(0, 0), [output]))
                if options.configuration == nil {
                    let advice = Message.adding_a_tsconfig_json_file_will_help_organize_projects_that_contain_both_TypeScript_and_JavaScript_files_Learn_more_at_https_Colon_Slash_Slashaka_ms_Slashtsconfig
                    diagnostic.chain.append(Diagnostic(advice, TextRange(0, 0)))
                }
            }
            if !seen.insert(output).inserted {
                let message = Message.cannot_write_file_0_because_it_would_be_overwritten_by_multiple_input_files
                add(Diagnostic(message, TextRange(0, 0), [output]))
            }
        }
    }

    /// Other projects rely on a composite one to know all of its files.
    mutating func checkFileList(_ roots: [String], directory: String) {
        guard options.composite.isTrue else { return }
        let listed = Set(roots.map { PathKey(Path.join(directory, $0)) })
        for file in outputs.emittedFiles where !listed.contains(PathKey(file.path)) {
            let message = Message.file_0_is_not_listed_within_the_file_list_of_project_1_Projects_must_list_all_files_or_use_an_include_pattern
            report(message, [file.path, options.configFilePath.string], about: file)
        }
    }

    mutating func checkOutputDirectories() {
        let writesDeclarationsElsewhere = options.getEmitDeclarations() && !options.declarationDir.isEmpty
        let hasDirectory = [options.outDir, options.rootDir, options.sourceRoot, options.mapRoot].contains { !$0.isEmpty }
        if hasDirectory || writesDeclarationsElsewhere { checkSourceDirectory() }
        if !options.noEmit.isTrue && !options.composite.isTrue && options.rootDir.isEmpty
            && (!options.outDir.isEmpty || writesDeclarationsElsewhere) {
            checkLayout()
        }
    }

    /// Checks that all files are where the layout of the output starts from.
    private mutating func checkSourceDirectory() {
        if options.rootDir.isEmpty && options.configuration == nil { return }
        // Capitals do not matter, but hardly any path differs only in those.
        let folder = outputs.sourceDirectory
        for file in outputs.emittedFiles
        where !Path.contains(folder, file.path) && !Path.contains(folder.lowercased(), file.path.lowercased()) {
            let message = Message.file_0_is_not_under_rootDir_1_rootDir_is_expected_to_contain_all_source_files
            report(message, [file.path, folder], about: file)
        }
    }

    /// Before version 6, the layout started from the deepest folder that has all files.
    private mutating func checkLayout() {
        guard let configuration = options.configuration, let common = OutputPaths.commonDirectory(of: outputs.emittedFiles),
            common != outputs.sourceDirectory
        else { return }
        let relative = Text(common).relative(toDirectory: Text(configuration.folder)).string
        let diagnostic = report(
            .the_common_source_directory_of_0_is_1_The_rootDir_setting_must_be_explicitly_set_to_this_or_another_path_to_adjust_your_output_s_file_layout,
            [Path.fileName(of: configuration.path), relative.hasPrefix(".") ? relative : "./" + relative],
            at: options.outDir.isEmpty ? ["declarationDir"] : ["outDir", "declarationDir"])
        diagnostic.chain.append(
            Diagnostic(.visit_https_Colon_Slash_Slashaka_ms_Slashts6_for_migration_information, TextRange(0, 0)))
    }
}
