/// Whether files are CommonJS or ES modules, and in which way an import looks for its module.
struct ModuleFormat {
    let options: CompilerOptions
    let fileName: Text
    let metaData: SourceFileMetaData

    /// What extension and `package.json` say in Node. A file's type is that of its package if its extension does not tell.
    static func implied(by fileName: Text, packageType: Text) -> ModuleKind {
        if fileName.hasExtension(among: [FileExtension.dmts, FileExtension.mts, FileExtension.mjs]) { return .esNext }
        if fileName.hasExtension(among: [FileExtension.dcts, FileExtension.cts, FileExtension.cjs]) { return .commonJS }
        guard fileName.hasExtension(among: [FileExtension.ts, FileExtension.tsx, FileExtension.js, FileExtension.jsx]) else { return .none }
        return packageType == "module" ? .esNext : .commonJS
    }

    /// The format of the emitted file if that is not simply what the options say.
    var impliedForEmit: ModuleKind {
        let module = options.getEmitModuleKind()
        let implied = metaData.impliedNodeFormat
        if module >= .node16 && module <= .nodeNext { return implied }
        if implied == .commonJS, metaData.packageJsonType == "commonjs" || fileName.hasExtension(among: [FileExtension.cjs, FileExtension.cts]) {
            return .commonJS
        }
        if implied == .esNext, metaData.packageJsonType == "module" || fileName.hasExtension(among: [FileExtension.mjs, FileExtension.mts]) {
            return .esNext
        }
        return .none
    }

    var emitted: ModuleKind {
        let implied = impliedForEmit
        return implied != .none ? implied : options.getEmitModuleKind()
    }

    /// Whether `import` and `require` of the same name can find different files.
    private var syntaxAffectsResolution: Bool {
        let resolution = options.getModuleResolutionKind()
        return resolution >= .node16 && resolution <= .nodeNext
            || options.resolvePackageJsonExports.isTrueOrUnknown || options.resolvePackageJsonImports.isTrueOrUnknown
    }

    var defaultResolutionMode: ModuleKind { syntaxAffectsResolution ? impliedForEmit : .none }

    /// How the module name at `usage` is looked for.
    func resolutionMode(at usage: Node) -> ModuleKind {
        let asked = Self.askedResolutionMode(at: usage)
        if asked != .none { return asked }
        return syntaxAffectsResolution ? emittedSyntax(at: usage) : .none
    }

    /// What `with { "resolution-mode": … }` asks for. Only imports of types can.
    private static func askedResolutionMode(at usage: Node) -> ModuleKind {
        let parent = usage.parent
        switch parent.kind {
        case .importDeclaration, .jsImportDeclaration, .exportDeclaration, .jsDocImportTag:
            return isExclusivelyTypeOnlyImportOrExport(parent) ? Self.attributes(of: parent).resolutionModeOverride : .none
        case .literalType where parent.parent.kind == .importType:
            return parent.parent.asImportTypeNode.attributes.asImportAttributes.resolutionModeOverride
        default: return .none
        }
    }

    private static func attributes(of node: Node) -> ImportAttributes {
        let attributes = switch node.kind {
        case .exportDeclaration: node.asExportDeclaration.attributes
        case .jsDocImportTag: node.asJSDocImportTag.attributes
        default: node.asImportDeclaration.attributes
        }
        return attributes.asImportAttributes
    }

    /// Whether the emitted file has `require` or `import` at `usage`.
    func emittedSyntax(at usage: Node) -> ModuleKind {
        let parent = usage.parent
        if isRequireCall(parent, false) || parent.kind == .externalModuleReference && parent.parent.kind == .importEqualsDeclaration {
            return .commonJS
        }
        let format = emitted
        let call = walkUpParenthesizedExpressions(parent)
        if isImportCall(call) { return isSourcePhaseImportCall(call) || !becomesRequire(format) ? .esNext : .commonJS }
        if format == .commonJS { return .commonJS }
        return format.isNonNodeESM || format == .preserve ? .esNext : .none
    }

    /// Whether `import()` is written as a call of `require`.
    private func becomesRequire(_ format: ModuleKind) -> Bool {
        let module = options.getEmitModuleKind()
        if module >= .node16 && module <= .nodeNext || module == .preserve { return false }
        return format < .es2015
    }

    // MARK: Module detection

    /// Whether the file is a module even without imports and exports.
    var isAlwaysModule: Bool {
        switch detection {
        case .force: true
        case .legacy: false
        case .auto: impliedForEmit == .esNext
            || fileName.hasExtension(among: [FileExtension.cjs, FileExtension.cts, FileExtension.mjs, FileExtension.mts])
        }
    }

    var jsxMakesModule: Bool { detection == .auto && (options.jsx == .reactJSX || options.jsx == .reactJSXDev) }

    private var detection: ModuleDetection {
        let module = options.getEmitModuleKind()
        let isNode = module >= .node16 && module <= .nodeNext
        return options.moduleDetection ?? (isNode ? .force : .auto)
    }
}

extension ImportAttributes {
    /// The text after `"resolution-mode":`, if there is any.
    var resolutionModeValue: Node? {
        let attribute = attributes.nodes.first { $0.name.text == "resolution-mode" } ?? .none
        let value = attribute.exists ? attribute.asImportAttribute.value : .none
        return value.exists && value.isStringLiteralLike ? value : nil
    }

    var resolutionModeOverride: ModuleKind {
        guard let value = resolutionModeValue else { return .none }
        return value.text == "import" ? .esNext : value.text == "require" ? .commonJS : .none
    }
}
