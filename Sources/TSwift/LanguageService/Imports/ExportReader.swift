/// Lists what the modules of a file export, the way Microsoft's language service does for auto-imports.
/// Must run inside of its checker.
struct ExportReader {
    let program: Program
    let checker: Checker
    /// The package that the file is read for. Empty for the project's own files.
    let package: String
    private let strings: SharedStrings
    private let file: SourceFileNode
    private let path: String
    private var exports: [ModuleExport] = []

    /// The module that is being read.
    private struct Place {
        let module: ModuleExport.Module
        let file: String
        var isUnresolved = false
    }

    static func exports(of file: ProgramFile, _ program: Program, _ checker: Checker, package: String = "",
                        strings: SharedStrings = SharedStrings()) -> [ModuleExport] {
        file.source.bindIfNeeded(checker.scanCache)
        var reader = ExportReader(file, program, checker, package, strings)
        reader.read()
        return reader.exports
    }

    private init(_ file: ProgramFile, _ program: Program, _ checker: Checker, _ package: String, _ strings: SharedStrings) {
        (self.program, self.checker, self.package, self.strings) = (program, checker, package, strings)
        (self.file, path) = (file.source.node.asSourceFile, file.path)
    }

    // MARK: Modules

    private mutating func read() {
        guard file.symbol.exists else { return readAmbientModules() }
        let own = Place(module: ModuleExport.Module(name: path), file: path)
        for (name, symbol) in file.symbol.exports where isDeclaredHere(symbol) { read(symbol, name, own) }
        for name in file.file.moduleAugmentations where !isGlobalScopeAugmentation(name.parent) {
            let place = place(ofAugmented: name.text.string)
            for (name, symbol) in name.parent.symbol.exports { read(symbol, name, place) }
        }
    }

    private mutating func readAmbientModules() {
        if file.file.ambientModuleNames.isEmpty { return }
        for statement in file.statements.nodes where isModuleWithStringLiteralName(statement) {
            let name = statement.name.text
            if name.bytes.contains(UInt8(ascii: "*")) { continue }
            let place = Place(module: ModuleExport.Module(name: name.string, isAmbient: true), file: "")
            for (name, symbol) in statement.symbol.exports { read(symbol, name, place) }
        }
    }

    /// The module that a `declare module "name"` in another module adds to.
    private func place(ofAugmented name: String) -> Place {
        guard Path.isRelative(name) || Path.isAbsolute(name) else {
            return Place(module: ModuleExport.Module(name: name, isAmbient: true), file: "")
        }
        let resolved = program.resolver.resolveModule(name, from: path, mode: .commonJS)
        let target = resolved.isResolved ? resolved.fileName.string : Path.join(Path.directory(of: path), name)
        return Place(module: ModuleExport.Module(name: target), file: target, isUnresolved: !resolved.isResolved)
    }

    /// The module that a symbol stands for.
    static func module(of symbol: Symbol, _ strings: SharedStrings = SharedStrings()) -> ModuleExport.Module? {
        guard symbol.exists, symbol.isExternalModule else { return nil }
        let declaration = getNonAugmentationDeclaration(symbol)
        if declaration.isNone { return nil }
        if declaration.kind == .sourceFile { return ModuleExport.Module(name: strings[declaration.asSourceFile.fileName]) }
        guard isModuleWithStringLiteralName(declaration) else { return nil }
        return ModuleExport.Module(name: strings[declaration.name.text], isAmbient: true)
    }

    // MARK: Exports

    private mutating func read(_ symbol: Symbol, _ name: Text, _ place: Place) {
        if symbol.flags.has(.prototype) { return }
        if name == SymbolName.exportStar { return readStars(symbol, place) }
        guard let syntax = syntax(of: symbol) else { return }
        let target = add(symbol, syntax, place)
        if syntax == .equals, target.exists, target.flags.has(.namespace) {
            for (name, member) in target.exports where name != SymbolName.exportStar && !isAddition(member) { add(member, syntax, place) }
        } else if syntax == .moduleExports, target.isNone {
            readProperties(of: symbol.declarationList[0].asBinaryExpression.right, place)
        }
    }

    private func isDeclaredHere(_ symbol: Symbol) -> Bool { symbol.declarationList.isEmpty || symbol.isDeclared(in: file) }

    /// Whether something only comes from a `declare module` in another file, which gets a turn of its own.
    private func isAddition(_ symbol: Symbol) -> Bool {
        !symbol.declarationList.isEmpty && symbol.declarationList.every { declaration in
            declaration.sourceFile != file && findAncestor(declaration, isExternalModuleAugmentation).exists
        }
    }

    /// `export * from "module"`, all of them at once.
    private mutating func readStars(_ symbol: Symbol, _ place: Place) {
        let own = symbol.parent.exports
        for (_, symbol) in checker.getExportsOfModule(symbol.parent) where own.lookup(symbol.name).0 != symbol {
            let module = Self.module(of: checker.getMergedSymbol(symbol.parent), strings)
            add(symbol, .star, place, target: module.map { ModuleExport.ID(module: $0, name: strings[symbolName(symbol)]) })
        }
    }

    /// `module.exports = { a, b: c }`
    private mutating func readProperties(of object: Node, _ place: Place) {
        guard object.kind == .objectLiteralExpression else { return }
        for property in object.asObjectLiteralExpression.properties.nodes {
            let isPlain = property.kind == .shorthandPropertyAssignment || property.kind == .propertyAssignment && property.name.kind == .identifier
            guard isPlain, case let member = object.symbol.members.lookup(property.name.text).0, member.exists else { continue }
            add(member, .moduleExports, place)
        }
    }

    private func syntax(of symbol: Symbol) -> ModuleExport.Syntax? {
        for declaration in symbol.declarationList {
            switch declaration.kind {
            case .exportSpecifier: return .named
            case .exportAssignment: return declaration.asExportAssignment.isExportEquals ? .equals : .defaultDeclaration
            case .binaryExpression:
                switch getAssignmentDeclarationKind(declaration) {
                case .moduleExports: return .moduleExports
                case .exportsProperty: return .exportsProperty
                default: continue
                }
            default: return checker.getCombinedModifierFlagsCached(declaration).has(.default) ? .defaultModifier : .modifier
            }
        }
        return nil
    }

    /// Returns what the export stands for, if it is another name for something. `target` says so for sure.
    @discardableResult
    private mutating func add(_ symbol: Symbol, _ syntax: ModuleExport.Syntax, _ place: Place, target known: ModuleExport.ID? = nil) -> Symbol {
        if symbol.flags.has(.prototype) || symbol.declarationList.isEmpty { return .none }
        let isAlias = symbol.flags.has(.alias)
        let target = isAlias ? resolve(symbol) : .none
        let named = target.exists ? target : symbol
        let declaration = (named.declarationList.isEmpty ? symbol : named).declarationList[0]
        var id: ModuleExport.ID?
        if target.exists {
            let module = Self.module(of: checker.getMergedSymbol(target.parent), strings)
                ?? ModuleExport.Module(name: strings[declaration.sourceFile.fileName])
            id = ModuleExport.ID(module: module, name: strings[symbolName(target)])
        }
        if isAlias, target.isNone, !package.isEmpty, isFromMissingModule(symbol) { return target }
        guard let name = name(of: symbol, target, id, place) else { return target }
        exports.append(ModuleExport(
            id: ModuleExport.ID(module: place.module, name: strings[symbolName(symbol)]), name: name, moduleFile: place.file, file: path,
            package: package, syntax: syntax,
            flags: target.exists ? checker.getSymbolFlags(target) : symbol.combinedLocalAndExportSymbolFlags,
            kind: isAlias && target.isNone ? .property : SymbolKind(checker: checker, location: declaration).kind(of: named),
            isTypeOnly: target.exists && checker.getTypeOnlyAliasDeclaration(symbol).exists,
            target: known ?? id, isUnresolved: place.isUnresolved))
        return target
    }

    /// What an alias stands for, nothing if that cannot be found.
    private func resolve(_ symbol: Symbol) -> Symbol {
        if !isNonLocalAlias(symbol, .none) { return symbol }
        let target = checker.getAliasedSymbol(symbol)
        return checker.isUnknownSymbol(target) ? .none : target
    }

    /// Packages mention others that need not be installed. What would come from those is of no use.
    private func isFromMissingModule(_ symbol: Symbol) -> Bool {
        let statement = findAncestor(symbol.declarationList[0]) { $0.kind == .exportDeclaration }
        guard statement.exists, statement.moduleSpecifier.exists else { return false }
        return checker.resolveExternalModuleName(statement.moduleSpecifier, statement.moduleSpecifier, true, .none).isNone
    }

    // MARK: Names

    /// The name to import something by. Nothing if there is none that could be used.
    private func name(of symbol: Symbol, _ target: Symbol, _ id: ModuleExport.ID?, _ place: Place) -> String? {
        let own = symbolName(symbol)
        guard own == SymbolName.default || own == SymbolName.exportEquals else {
            let name = strings[own]
            return Self.isUsable(name) ? name : nil
        }
        if let name = Self.declaredName(of: symbol), Self.isUsable(name) { return name }
        if let name = id?.name, Self.isUsable(name) { return name }
        if target.exists, let name = Self.declaredName(of: target), Self.isUsable(name) { return name }
        let source = target.exists && !target.declarationList.isEmpty ? target.declarationList[0].sourceFile.fileName.string : place.file
        return Self.identifier(for: source.isEmpty ? place.module.name : source)
    }

    private static func isUsable(_ name: String) -> Bool {
        !name.isEmpty && name != "_default" && name != "default" && name != "export="
    }

    /// What a default export is called where it is declared.
    private static func declaredName(of symbol: Symbol) -> String? {
        let local = getLocalSymbolForExportDefault(symbol)
        let symbol = local.exists ? local : symbol
        for declaration in symbol.declarationList {
            if declaration.kind == .exportAssignment {
                let value = skipOuterExpressions(declaration.expression, .all)
                if value.kind == .identifier { return value.text.string }
                continue
            }
            if declaration.kind == .exportSpecifier, declaration.symbol.flags == .alias, declaration.propertyName.exists {
                if declaration.propertyName.kind == .identifier { return declaration.propertyName.text.string }
                continue
            }
            let name = getNameOfDeclaration(declaration)
            if name.exists, name.kind == .identifier { return name.text.string }
            if symbol.parent.exists, !isExternalModuleSymbol(symbol.parent) { return symbolName(symbol.parent).string }
        }
        return nil
    }

    /// Makes a name out of a path: `./some-file.ts` gives `someFile`.
    static func identifier(for path: String) -> String {
        var stem = path
        if let dot = Path.fileName(of: path).lastIndex(of: ".") {
            let fileExtension = Text(path).knownExtension
            let length = fileExtension.isEmpty ? Path.fileName(of: path)[dot...].count : fileExtension.count
            stem = String(path.dropLast(length))
        }
        if stem.hasSuffix("/index") { stem = String(stem.dropLast(6)) }
        var (result, startsWord) = ("", false)
        for (index, scalar) in Path.fileName(of: stem).unicodeScalars.enumerated() {
            let char = Char(unicodeScalarLiteral: scalar)
            let isValid = index == 0 ? char.isIdentifierStart : char.isIdentifierPart
            if isValid { result += startsWord ? String(scalar).uppercased() : String(scalar) }
            startsWord = !isValid
        }
        return result.isEmpty || Text(result).isReservedWord ? "_" + result : result
    }
}

extension Text {
    /// Whether nothing can be called this.
    var isReservedWord: Bool { WellKnown.kind(of: self).isReservedInModules }
}
