extension OptionChecker {
    mutating func checkRemovedOptions() {
        if !options.baseUrl.isEmpty { removed("baseUrl", instead: baseUrlReplacement) }
        if !options.outFile.isEmpty { removed("outFile") }
        if options.target == .es5 { removed("target", "ES5") }
        if [.amd, .system, .umd].contains(options.module) { removed("module", options.module.name.string) }
        if options.moduleResolution == .classic { removed("moduleResolution", "Classic") }
        if options.alwaysStrict == .false { removed("alwaysStrict", "false") }
        if options.esModuleInterop == .false { removed("esModuleInterop", "false") }
        if options.allowSyntheticDefaultImports == .false { removed("allowSyntheticDefaultImports", "false") }
        if options.moduleResolution == .node10 { removed("moduleResolution", "node10") }
        if options.downlevelIteration != .unknown { removed("downlevelIteration") }
    }

    private mutating func removed(_ name: String, _ value: String? = nil, instead: String? = nil) {
        let diagnostic =
            if let value {
                report(
                    .option_0_1_has_been_removed_Please_remove_it_from_your_configuration, [name, value], at: [name],
                    onValue: true)
            } else {
                report(.option_0_has_been_removed_Please_remove_it_from_your_configuration, [name], at: [name])
            }
        if let instead { diagnostic.chain.append(Diagnostic(.use_0_instead, TextRange(0, 0), [instead])) }
    }

    private var baseUrlReplacement: String? {
        guard let folder = options.configuration?.folder else { return nil }
        let relative = options.baseUrl.relative(toDirectory: Text(folder)).string
        return "\"paths\": {\"*\": [\"\(relative.hasPrefix(".") ? relative : "./" + relative)/*\"]}"
    }

    mutating func checkEmitOptions() {
        let needsOne = Message.option_0_cannot_be_specified_without_specifying_option_1
        let needsOneOfTwo = Message.option_0_cannot_be_specified_without_specifying_option_1_or_option_2
        let excludes = Message.option_0_cannot_be_specified_with_option_1
        let emitsDeclarations = options.getEmitDeclarations()

        if !options.getStrictOptionValue(options.strictNullChecks) {
            if options.strictPropertyInitialization.isTrue { conflict(needsOne, "strictPropertyInitialization", "strictNullChecks") }
            if options.exactOptionalPropertyTypes.isTrue { conflict(needsOne, "exactOptionalPropertyTypes", "strictNullChecks") }
        }
        if options.isolatedDeclarations.isTrue {
            if options.getAllowJS() { conflict(excludes, "allowJs", "isolatedDeclarations") }
            if !emitsDeclarations { conflict(needsOneOfTwo, "isolatedDeclarations", "declaration", "composite") }
        }
        if options.inlineSourceMap.isTrue {
            if options.sourceMap.isTrue { conflict(excludes, "sourceMap", "inlineSourceMap") }
            if !options.mapRoot.isEmpty { conflict(excludes, "mapRoot", "inlineSourceMap") }
        }
        if options.composite.isTrue {
            if options.declaration == .false { conflict(.composite_projects_may_not_disable_declaration_emit, "declaration") }
            if options.incremental == .false { conflict(.composite_projects_may_not_disable_incremental_compilation, "declaration") }
        }
        if options.incremental.isTrue && options.tsBuildInfoFile.isEmpty && options.configFilePath.isEmpty {
            report(.option_incremental_is_only_valid_with_a_known_configuration_file_like_tsconfig_json_or_when_tsBuildInfoFile_is_explicitly_provided)
        }
        if !options.sourceMap.isTrue && !options.inlineSourceMap.isTrue {
            let message = Message.option_0_can_only_be_used_when_either_option_inlineSourceMap_or_option_sourceMap_is_provided
            if options.inlineSources.isTrue { conflict(message, "inlineSources") }
            if !options.sourceRoot.isEmpty { conflict(message, "sourceRoot") }
        }
        if !options.mapRoot.isEmpty && !options.sourceMap.isTrue && !options.declarationMap.isTrue {
            conflict(needsOneOfTwo, "mapRoot", "sourceMap", "declarationMap")
        }
        if !emitsDeclarations {
            if !options.declarationDir.isEmpty { conflict(needsOneOfTwo, "declarationDir", "declaration", "composite") }
            if options.declarationMap.isTrue { conflict(needsOneOfTwo, "declarationMap", "declaration", "composite") }
            if options.emitDeclarationOnly.isTrue { conflict(needsOneOfTwo, "emitDeclarationOnly", "declaration", "composite") }
        }
        if options.hasLib && options.noLib.isTrue { conflict(excludes, "lib", "noLib") }
        if options.getIsolatedModules() && options.preserveConstEnums == .false {
            let cause = options.verbatimModuleSyntax.isTrue ? "verbatimModuleSyntax" : "isolatedModules"
            conflict(.option_preserveConstEnums_cannot_be_disabled_when_0_is_enabled, cause, "preserveConstEnums")
        }
        if options.checkJs.isTrue && !options.getAllowJS() { conflict(needsOne, "checkJs", "allowJs") }
        if options.emitDecoratorMetadata.isTrue && !options.experimentalDecorators.isTrue {
            conflict(needsOne, "emitDecoratorMetadata", "experimentalDecorators")
        }
    }

    mutating func checkJSXOptions() {
        let badWithJSX = Message.option_0_cannot_be_specified_when_option_jsx_is_1
        let isAutomatic = options.jsx == .reactJSX || options.jsx == .reactJSXDev
        let jsx = options.jsx == .reactJSX ? "react-jsx" : "react-jsxdev"
        let (factory, fragment, namespace) = (options.jsxFactory, options.jsxFragmentFactory, options.reactNamespace)

        if !factory.isEmpty {
            if !namespace.isEmpty { conflict(.option_0_cannot_be_specified_with_option_1, "reactNamespace", "jsxFactory") }
            if isAutomatic { conflict(badWithJSX, "jsxFactory", jsx) }
            if !factory.isEntityName {
                report(
                    .invalid_value_for_jsxFactory_0_is_not_a_valid_identifier_or_qualified_name, [factory.string],
                    at: ["jsxFactory"], onValue: true)
            }
        } else if !namespace.isEmpty && !isIdentifierText(namespace, .standard) {
            report(
                .invalid_value_for_reactNamespace_0_is_not_a_valid_identifier, [namespace.string], at: ["reactNamespace"],
                onValue: true)
        }
        if !fragment.isEmpty {
            if factory.isEmpty {
                conflict(.option_0_cannot_be_specified_without_specifying_option_1, "jsxFragmentFactory", "jsxFactory")
            }
            if isAutomatic { conflict(badWithJSX, "jsxFragmentFactory", jsx) }
            if !fragment.isEntityName {
                report(
                    .invalid_value_for_jsxFragmentFactory_0_is_not_a_valid_identifier_or_qualified_name, [fragment.string],
                    at: ["jsxFragmentFactory"], onValue: true)
            }
        }
        if !namespace.isEmpty && isAutomatic { conflict(badWithJSX, "reactNamespace", jsx) }
        if !options.jsxImportSource.isEmpty && options.jsx == .react { conflict(badWithJSX, "jsxImportSource", "react") }
    }

    mutating func checkModuleOptions() {
        if options.allowImportingTsExtensions.isTrue && !options.noEmit.isTrue && !options.emitDeclarationOnly.isTrue
            && !options.rewriteRelativeImportExtensions.isTrue {
            report(
                .option_allowImportingTsExtensions_can_only_be_used_when_one_of_noEmit_emitDeclarationOnly_or_rewriteRelativeImportExtensions_is_set,
                [], at: ["allowImportingTsExtensions"], onValue: true)
        }

        let (kind, resolution) = (options.getEmitModuleKind(), options.getModuleResolutionKind())
        let resolvesAsNode = resolution >= .node16 && resolution <= .nodeNext
        let isNode = kind >= .node16 && kind <= .nodeNext
        if !resolvesAsNode && resolution != .bundler {
            let message = Message.option_0_can_only_be_used_when_moduleResolution_is_set_to_node16_nodenext_or_bundler
            if options.resolvePackageJsonExports.isTrue { conflict(message, "resolvePackageJsonExports") }
            if options.resolvePackageJsonImports.isTrue { conflict(message, "resolvePackageJsonImports") }
            if options.customConditions.exists { conflict(message, "customConditions") }
        }
        if resolution == .bundler && !kind.isNonNodeESM && kind != .preserve && kind != .commonJS {
            report(
                .option_0_can_only_be_used_when_module_is_set_to_preserve_commonjs_or_es2015_or_later, ["bundler"],
                at: ["moduleResolution"], onValue: true)
        }
        if isNode && !resolvesAsNode {
            report(
                .option_moduleResolution_must_be_set_to_0_or_left_unspecified_when_option_module_is_set_to_1,
                [kind == .nodeNext ? "NodeNext" : "Node16", kind.name.string], at: ["moduleResolution"], onValue: true)
        } else if resolvesAsNode && !isNode {
            let name = resolution == .nodeNext ? "NodeNext" : "Node16"
            report(
                .option_module_must_be_set_to_0_when_option_moduleResolution_is_set_to_1, [name, name], at: ["module"],
                onValue: true)
        }
    }

    // MARK: The `paths` option

    mutating func checkPaths() {
        for (pattern, targets) in options.paths.entries {
            if PathPattern(pattern) == nil {
                reportPath(.pattern_0_can_have_at_most_one_Asterisk_character, [pattern], pattern)
            }
            if targets.isEmpty {
                reportPath(.substitutions_for_pattern_0_shouldn_t_be_an_empty_array, [pattern], pattern, onValue: true)
            }
            for (index, target) in targets.enumerated() {
                if PathPattern(target) == nil {
                    let message = Message.substitution_0_in_pattern_1_can_have_at_most_one_Asterisk_character
                    reportPath(message, [target, pattern], pattern, target: index)
                }
                if !Text(target).isRelativePath && !Text(target).isRootedPath {
                    let message = Message.non_relative_paths_are_not_allowed_Did_you_forget_a_leading_Slash
                    reportPath(message, [], pattern, target: index)
                } else if target.hasPrefix("//") || Path.isOnNetwork(Path.join("/", target)) {
                    reportPath(.network_path_0_is_not_supported, [target], pattern, target: index)
                }
            }
        }
    }

    private mutating func reportPath(
        _ message: Message, _ arguments: [String], _ pattern: String, onValue: Bool = false, target: Int? = nil
    ) {
        guard let file = options.configuration, let paths = file.option("paths"),
            let member = ConfigurationFile.members(of: paths.value).first(where: { $0.name == pattern })
        else {
            report(message, arguments)
            return
        }
        guard let target else {
            add(file.diagnostic(message, arguments, at: onValue ? member.value : member.nameNode))
            return
        }
        let targets = ConfigurationFile.elements(of: member.value)
        guard target < targets.count else {
            report(message, arguments)
            return
        }
        add(file.diagnostic(message, arguments, at: targets[target]))
    }
}

extension Text {
    /// Whether this is a name, or several with dots between them.
    fileprivate var isEntityName: Bool {
        string.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { isIdentifierText(Text(String($0)), .standard) }
    }
}
