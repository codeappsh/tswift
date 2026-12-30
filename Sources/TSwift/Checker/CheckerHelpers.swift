nonisolated(unsafe) let signatureKeyErased: TypeKey = TypeKey(of: "-")
nonisolated(unsafe) let signatureKeyCanonical: TypeKey = TypeKey(of: "*")
nonisolated(unsafe) let signatureKeyBase: TypeKey = TypeKey(of: "#")
nonisolated(unsafe) let signatureKeyInner: TypeKey = TypeKey(of: "<")
nonisolated(unsafe) let signatureKeyOuter: TypeKey = TypeKey(of: ">")
nonisolated(unsafe) let intrinsicTypeKinds: Map<Text, IntrinsicTypeKind> = CurrentArena.shared { Map<Text, IntrinsicTypeKind>([(Text("Uppercase"), .uppercase), (Text("Lowercase"), .lowercase), (Text("Capitalize"), .capitalize), (Text("Uncapitalize"), .uncapitalize), (Text("NoInfer"), .noInfer)]) }
func createFileIndexMap(_ files: Slice<SourceFileNode>) -> Map<SourceFileNode, Int> {
    let result = Map<SourceFileNode, Int>.make()
    for (i, file) in files.enumerated() {
        result[file] = i
    }
    return result
}

func countGlobalSymbols(_ files: Slice<SourceFileNode>) -> Int {
    var count = 0
    for file in files {
        if !isExternalOrCommonJSModule(file) {
            count += file.locals.count
        }
    }
    return count
}

func getGlobalTypeDeclaration(_ symbol: Symbol) -> Node {
    for declaration in symbol.declarationList {
        switch declaration.kind {
        case .classDeclaration, .interfaceDeclaration, .enumDeclaration, .typeAliasDeclaration:
            return declaration
        default:
            break
        }
    }
    return .none
}

func isPrimitiveTypeName(_ s: Text) -> Bool {
    return s == "any" || s == "string" || s == "number" || s == "boolean" || s == "never" || s == "unknown"
}

func isES2015OrLaterConstructorName(_ s: Text) -> Bool {
    return s == "Promise" || s == "Symbol" || s == "Map" || s == "WeakMap" || s == "Set" || s == "WeakSet"
}

func isImmediatelyUsedInInitializerOfBlockScopedVariable(_ declaration: Node, _ usage: Node, _ declContainer: Node) -> Bool {
    switch declaration.parent.parent.kind {
    case .variableStatement, .forStatement, .forOfStatement:
        // variable statement/for/for-of statement case,
        // use site should not be inside variable declaration (initializer of declaration or binding element)
        if isSameScopeDescendentOf(usage, declaration, declContainer) {
            return true
        }
    default:
        break
    }
    // ForIn/ForOf case - use site should not be used in expression part
    let grandparent = declaration.parent.parent
    return isForInOrOfStatement(grandparent) && isSameScopeDescendentOf(usage, grandparent.expression, declContainer)
}

// Starting from 'initial' node walk up the parent chain until 'stopAt' node is reached.
// If at any point current node is equal to 'parent' node - return true.
// If current node is an IIFE, continue walking up.
// Return false if 'stopAt' node is reached or isFunctionLike(current) === true.
func isSameScopeDescendentOf(_ initial: Node, _ parent: Node, _ stopAt: Node) -> Bool {
    if parent.isNone {
        return false
    }
    var n = initial
    while n.exists {
        if n == parent {
            return true
        }
        if n == stopAt || n.isFunctionLike && (getImmediatelyInvokedFunctionExpression(n).isNone || getFunctionFlags(n).has(.asyncGenerator)) {
            return false
        }
        n = n.parent
    }
    return false
}

// isPropertyImmediatelyReferencedWithinDeclaration is used for detecting ES-standard class field use-before-def errors
func isPropertyImmediatelyReferencedWithinDeclaration(_ declaration: Node, _ usage: Node, _ stopAtAnyPropertyDeclaration: Bool) -> Bool {
    // always legal if usage is after declaration
    if usage.end > declaration.end {
        return false
    }
    // still might be legal if usage is deferred (e.g. x: any = () => this.x)
    // otherwise illegal if immediately referenced within the declaration (e.g. x: any = this.x)
    var node = usage
    while node.exists && node != declaration {
        switch node.kind {
        case .arrowFunction:
            return false
        case .propertyDeclaration:
            // even when stopping at any property declaration, they need to come from the same class
            return stopAtAnyPropertyDeclaration && ((declaration.kind == .propertyDeclaration && node.parent == declaration.parent) || (isParameterPropertyDeclaration(declaration, declaration.parent) && node.parent == declaration.parent.parent))
        case .block:
            switch node.parent.kind {
            case .methodDeclaration, .getAccessor, .setAccessor:
                return false
            default:
                break
            }
        default:
            break
        }
        node = node.parent
    }
    return true
}

func isInstancePropertyWithInitializerOrPrivateIdentifierProperty(_ n: Node) -> Bool {
    return isPrivateIdentifierClassElementDeclaration(n) || n.kind == .propertyDeclaration && !isStatic(n) && n.initializer.exists
}

func superCallIsRootLevelInConstructor(_ superCall: Node, _ body: Node) -> Bool {
    let superCallParent = walkUpParenthesizedExpressions(superCall.parent)
    return superCallParent.kind == .expressionStatement && superCallParent.parent == body
}

func nodeImmediatelyReferencesSuperOrThis(_ node: Node) -> Bool {
    switch node.kind {
    case .superKeyword, .thisKeyword:
        return true
    case .arrowFunction, .functionDeclaration, .functionExpression, .propertyDeclaration:
        return false
    case .block:
        switch node.parent.kind {
        case .constructor, .methodDeclaration, .getAccessor, .setAccessor:
            return false
        default:
            break
        }
    default:
        break
    }
    return node.forEachChild(nodeImmediatelyReferencesSuperOrThis)
}

func isInstantiatedModule(_ node: Node, _ preserveConstEnums: Bool) -> Bool {
    let moduleState = getModuleInstanceState(node)
    return moduleState == .instantiated || preserveConstEnums && moduleState == .constEnumOnly
}

func getFirstNonAmbientClassOrFunctionDeclaration(_ symbol: Symbol) -> Node {
    for declaration in symbol.declarationList {
        if (declaration.kind == .classDeclaration || declaration.kind == .functionDeclaration && declaration.body.isPresent) && !declaration.flags.has(.ambient) {
            return declaration
        }
    }
    return .none
}

func hasTypeJsonImportAttribute(_ node: Node) -> Bool {
    let attributes = node.asImportDeclaration.attributes
    return attributes.exists && attributes.asImportAttributes.attributes.nodes.some({ attr in attr.name.text == "type" && attr.asImportAttribute.value.isStringLiteralLike && attr.asImportAttribute.value.text == "json" })
}

func isContainedByNamespace(_ node: Node) -> Bool {
    var container = node.parent
    if !(container.kind == .sourceFile) {
        container = container.parent
    }
    return container.kind == .moduleDeclaration && !isAmbientModule(container)
}

func getVerbatimModuleSyntaxErrorMessage(_ node: Node) -> Message! {
    let sourceFile = node.sourceFile
    let fileName = sourceFile.fileName
    // Check if the file is .cts or .cjs (CommonJS-specific extensions)
    if fileName.hasExtension(among: [FileExtension.cts, FileExtension.cjs]) {
        return .eCMAScript_imports_and_exports_cannot_be_written_in_a_CommonJS_file_under_verbatimModuleSyntax
    }
    // For .ts, .tsx, .js, etc.
    return .eCMAScript_imports_and_exports_cannot_be_written_in_a_CommonJS_file_under_verbatimModuleSyntax_Adjust_the_type_field_in_the_nearest_package_json_to_make_this_file_an_ECMAScript_module_or_adjust_your_verbatimModuleSyntax_module_and_moduleResolution_settings_in_TypeScript
}

func isNotOverload(_ node: Node) -> Bool {
    return !(node.kind == .functionDeclaration) && !(node.kind == .methodDeclaration) || node.body.exists
}

func isES2015OrLaterIterable(_ n: Text) -> Bool {
    switch n {
    case "Float32Array", "Float64Array", "Int16Array", "Int32Array", "Int8Array", "NodeList", "Uint16Array", "Uint32Array", "Uint8Array", "Uint8ClampedArray":
        return true
    default:
        break
    }
    return false
}

func isIdentifierThatStartsWithUnderscore(_ node: Node) -> Bool {
    return node.kind == .identifier && !node.text.isEmpty && node.text[0] == 0x5f
}

func importClauseFromImported(_ node: Node) -> Node {
    switch node.kind {
    case .importClause:
        return node
    case .namespaceImport:
        return node.parent
    default:
        return node.parent.parent
    }
}

func hasTypeParameterByName(_ typeParameters: Slice<Type>, _ name: Text) -> Bool {
    return typeParameters.some({ tp in tp.symbol.name == name })
}

func getUniqueTypeParameterName(_ typeParameters: Slice<Type>, _ baseName: Text) -> Text {
    var baseName = baseName
    while baseName.count > 1 && baseName[baseName.count - 1] >= 0x30 && baseName[baseName.count - 1] <= 0x39 {
        baseName = baseName.prefix(baseName.count - 1)
    }
    var index = 1
    while true {
        let augmentedName = baseName + Text(number: index)
        if !hasTypeParameterByName(typeParameters, augmentedName) {
            return augmentedName
        }
        index += 1
    }
}

func isSpreadIntoCallOrNew(_ node: Node) -> Bool {
    let parent = walkUpParenthesizedExpressions(node.parent)
    return parent.kind == .spreadElement && isCallOrNewExpression(parent.parent)
}

func someSignature(_ signatures: Slice<Signature>, _ f: (Signature) -> Bool) -> Bool {
    for sig in signatures {
        if sig.composite.exists && sig.composite.isUnion && sig.composite.signatures.some(f) || sig.composite.isNone && f(sig) {
            return true
        }
    }
    return false
}

func signatureHasLiteralTypes(_ s: Signature) -> Bool {
    return s.flags.has(.hasLiteralTypes)
}

func acceptsVoid(_ t: Type) -> Bool {
    return t.flags.has(.void)
}

func getErrorNodeForCallNode(_ node: Node) -> Node {
    var node = node
    if node.kind == .callExpression {
        node = node.expression
        if node.kind == .propertyAccessExpression {
            node = node.name
        }
    }
    return node
}

func hasCommonDomTypeName(_ t: Type) -> Bool {
    if t.symbol.isNone {
        return false
    }
    let name = t.symbol.name
    return name == "EventTarget" || name == "Node" || name == "Element" || name.hasPrefix(Text("HTML")) && name.hasSuffix(Text("Element"))
}

func getThisParameterFromNodeContext(_ node: Node) -> Node {
    let thisContainer = getThisContainer(node, false, false)
    if thisContainer.exists && thisContainer.isFunctionLike {
        return getThisParameter(thisContainer)
    }
    return .none
}

func createDiagnosticForNode(_ node: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
    return newDiagnosticForNode(node, message, args)
}

func getAdjustedNodeForError(_ node: Node) -> Node {
    let name = getNameOfDeclaration(node)
    if name.exists {
        return name
    }
    return node
}

func getFirstDeclaration(_ symbol: Symbol) -> Node {
    if !symbol.declarationList.isEmpty {
        return symbol.declarationList[0]
    }
    return .none
}

func getExcludedSymbolFlags(_ flags: SymbolFlags) -> SymbolFlags {
    var result: SymbolFlags = .none
    if flags.has(.blockScopedVariable) {
        result |= .blockScopedVariableExcludes
    }
    if flags.has(.functionScopedVariable) {
        result |= .functionScopedVariableExcludes
    }
    if flags.has(.property) {
        result |= .propertyExcludes
    }
    if flags.has(.enumMember) {
        result |= .enumMemberExcludes
    }
    if flags.has(.function) {
        result |= .functionExcludes
    }
    if flags.has(.class) {
        result |= .classExcludes
    }
    if flags.has(.interface) {
        result |= .interfaceExcludes
    }
    if flags.has(.regularEnum) {
        result |= .regularEnumExcludes
    }
    if flags.has(.constEnum) {
        result |= .constEnumExcludes
    }
    if flags.has(.valueModule) {
        result |= .valueModuleExcludes
    }
    if flags.has(.method) {
        result |= .methodExcludes
    }
    if flags.has(.getAccessor) {
        result |= .getAccessorExcludes
    }
    if flags.has(.setAccessor) {
        result |= .setAccessorExcludes
    }
    if flags.has(.typeParameter) {
        result |= .typeParameterExcludes
    }
    if flags.has(.typeAlias) {
        result |= .typeAliasExcludes
    }
    if flags.has(.alias) {
        result |= .aliasExcludes
    }
    if flags.has(.replaceableByMethod) {
        result &= ~.method
    }
    return result
}

func getModuleSpecifierFromNode(_ node: Node) -> Node {
    switch node.kind {
    case .importDeclaration, .jsImportDeclaration:
        return node.moduleSpecifier
    case .exportDeclaration:
        return node.moduleSpecifier
    default:
        break
    }
    fatalError("\(Text("Unhandled case in getModuleSpecifierFromNode: ") + Text(node.kind.text))")
}

func resolutionExtensionIsTSOrJson(_ ext: Text) -> Bool {
    return FileExtension.isTypeScript(ext) || ext == FileExtension.json
}

func isESMFormatImportImportingCommonjsFormatFile(_ usageMode: ModuleKind, _ targetMode: ModuleKind) -> Bool {
    return usageMode == .esNext && targetMode == .commonJS
}

// isModuleWrapperSymbol reports whether symbol is that of the object type
// wrapping a module for a synthetic default import, which has the module's
// declarations. A module is never within the scope of a type parameter.
func isModuleWrapperSymbol(_ symbol: Symbol) -> Bool {
    let d = symbol.declarationList[0]
    return d.kind == .sourceFile || d.kind == .moduleDeclaration
}

func isNotReplacableByMethod(_ decl: Node) -> Bool {
    return !decl.symbol.flags.has(.replaceableByMethod)
}

func signatureHasRestParameter(_ sig: Signature) -> Bool {
    return sig.flags.has(.hasRestParameter)
}

func getTypeListKey(_ types: Slice<Type>) -> TypeKey {
    var b = TypeKey()
    b.add(types)
    return b
}

func getAliasKey(_ alias: TypeAlias) -> TypeKey {
    var b = TypeKey()
    b.add(alias: alias)
    return b
}

func getUnionKey(_ types: Slice<Type>, _ origin: Type, _ alias: TypeAlias) -> TypeKey {
    var b = TypeKey()
    if origin.isNone {
        b.add(types)
    } else if origin.flags.has(.union) {
        b.add(UInt32(0x7c))
        b.add(origin.types)
    } else if origin.flags.has(.intersection) {
        b.add(UInt32(0x26))
        b.add(origin.types)
    } else if origin.flags.has(.index) {
        // origin type id alone is insufficient, as `keyof x` may resolve to multiple WIP values while `x` is still resolving
        b.add(UInt32(0x23))
        b.add(origin)
        b.add(UInt32(0x7c))
        b.add(types)
    } else {
        fatalError("Unhandled case in getUnionKey")
    }
    b.add(alias: alias)
    return b
}

func getIntersectionKey(_ types: Slice<Type>, _ flags: IntersectionFlags, _ alias: TypeAlias) -> TypeKey {
    var b = TypeKey()
    b.add(types)
    if !flags.has(.noConstraintReduction) {
        b.add(alias: alias)
    } else {
        b.add(UInt32(0x2a))
    }
    return b
}

func getTupleKey(_ elementInfos: Slice<TupleElement>, _ readonly: Bool) -> TypeKey {
    var b = TypeKey()
    for e in elementInfos {
        if e.flags.has(.required) {
            b.add(UInt32(0x23))
        } else if e.flags.has(.optional) {
            b.add(UInt32(0x3f))
        } else if e.flags.has(.rest) {
            b.add(UInt32(0x2e))
        } else {
            b.add(UInt32(0x2a))
        }
        if e.labeledDeclaration.exists {
            b.add(e.labeledDeclaration)
        }
    }
    if readonly {
        b.add(UInt32(0x21))
    }
    return b
}

func getTypeAliasInstantiationKey(_ typeArguments: Slice<Type>, _ alias: TypeAlias) -> TypeKey {
    return getTypeInstantiationKey(typeArguments, alias, false)
}

func getTypeInstantiationKey(_ typeArguments: Slice<Type>, _ alias: TypeAlias, _ singleSignature: Bool) -> TypeKey {
    var b = TypeKey()
    b.add(typeArguments)
    b.add(alias: alias)
    if singleSignature {
        b.add(UInt32(0x21))
    }
    return b
}

func getIndexedAccessKey(_ objectType: Type, _ indexType: Type, _ accessFlags: AccessFlags, _ alias: TypeAlias) -> TypeKey {
    var b = TypeKey()
    b.add(objectType)
    b.add(indexType)
    b.add(Int(accessFlags.raw))
    b.add(alias: alias)
    return b
}

func getTemplateTypeKey(_ texts: Slice<Text>, _ types: Slice<Type>) -> TypeKey {
    var b = TypeKey()
    b.add(types)
    b.add(UInt32(0x7c))
    for s in texts {
        b.add(s.count)
    }
    b.add(UInt32(0x7c))
    for s in texts {
        b.add(s)
    }
    return b
}

func getConditionalTypeKey(_ typeArguments: Slice<Type>, _ alias: TypeAlias, _ forConstraint: Bool) -> TypeKey {
    var b = TypeKey()
    b.add(typeArguments)
    b.add(alias: alias)
    if forConstraint {
        b.add(UInt32(0x21))
    }
    return b
}

func getNodeListKey(_ nodes: Slice<Node>) -> TypeKey {
    var b = TypeKey()
    b.add(nodes.count)
    for n in nodes {
        b.add(n)
    }
    return b
}

func isNonDeferredTypeReference(_ t: Type) -> Bool {
    return t.objectFlags.has(.reference) && t.node.isNone
}

// Return true if type parameter originates in an unconstrained declaration in a type parameter list
func isUnconstrainedTypeParameter(_ tp: Type) -> Bool {
    var target = tp.target
    if target.isNone {
        target = tp
    }
    if target.symbol.isNone {
        return false
    }
    for d in target.symbol.declarationList {
        if d.kind == .typeParameter && (d.asTypeParameterDeclaration.constraint.exists || d.parent.kind == .mappedType || d.parent.kind == .inferType) {
            return false
        }
    }
    return true
}

// Looks up a value member on a non-mapped object type whose members are already resolved,
// matching getPropertyOfTypeEx(t, name, skipObjectFunctionPropertyAugment, false).
// Reports false when full lookup is needed (unresolved, mapped, or value-module types,
// symbols without SymbolFlagsValue, or missing members when Object/Function augmentation applies).
func getValueMemberOfResolvedObjectType(_ t: Type, _ name: Text, _ skipObjectFunctionPropertyAugment: Bool) -> (Symbol, Bool) {
    if t.flags != .object || t.objectFlags & (.mapped | .membersResolved) != .membersResolved || t.symbol.exists && t.symbol.flags.has(.valueModule) {
        return (.none, false)
    }
    let prop = Checker.current.member(name, of: t)
    if prop.isNone {
        return (.none, skipObjectFunctionPropertyAugment)
    }
    return (prop, prop.flags.has(.value))
}

func findIndexInfo(_ indexInfos: Slice<IndexInfo>, _ keyType: Type) -> IndexInfo {
    for info in indexInfos {
        if info.keyType == keyType {
            return info
        }
    }
    return .none
}

func getBaseTypeNodeOfClass(_ t: Type) -> Node {
    let decl = getClassLikeDeclarationOfSymbol(t.symbol)
    if decl.exists {
        return getClassExtendsHeritageElement(decl)
    }
    return .none
}

func getTargetType(_ t: Type) -> Type {
    if t.objectFlags.has(.reference) {
        return t.target
    }
    return t
}

// Reports whether addInheritedMembers would add the base symbol to the given symbols.
func isInheritedMember(_ symbols: SymbolTable, _ base: Symbol) -> Bool {
    if isStaticPrivateIdentifierProperty(base) {
        return false
    }
    let (s, ok) = symbols.lookup(base.name)
    return !ok || !s.flags.has(.value)
}

func isLateBindableAST(_ node: Node) -> Bool {
    var expr: Node = .none
    if node.kind == .computedPropertyName {
        expr = node.expression
    } else if node.kind == .elementAccessExpression {
        expr = node.asElementAccessExpression.argumentExpression
    }
    return expr.exists && isEntityNameExpression(expr)
}

func getEffectiveSetAccessorTypeAnnotationNode(_ node: Node) -> Node {
    let param = getSetAccessorValueParameter(node)
    if param.exists {
        return param.type
    }
    return .none
}

func mayReturnNever(_ fn: Node) -> Bool {
    switch fn.kind {
    case .functionExpression, .arrowFunction:
        return true
    case .methodDeclaration:
        return fn.parent.kind == .objectLiteralExpression
    default:
        break
    }
    return false
}

// Returns true if the parameter or class/interface member given by the symbol is free of "this" references. The
// function may return false for symbols that are actually free of "this" references because it is not
// feasible to perform a complete analysis in all cases. In particular, property members with types
// inferred from their initializers and function members with inferred return types are conservatively
// assumed not to be free of "this" references.
func isThisless(_ symbol: Symbol) -> Bool {
    if symbol.declarationList.count == 1 {
        let declaration = symbol.declarationList[0]
        if declaration.exists {
            switch declaration.kind {
            case .parameter:
                return isThislessVariableLikeDeclaration(declaration)
            case .propertyDeclaration, .propertySignature:
                return isThislessVariableLikeDeclaration(declaration)
            case .methodDeclaration, .methodSignature, .constructor, .getAccessor, .setAccessor:
                return isThislessFunctionLikeDeclaration(declaration)
            default:
                break
            }
        }
    }
    return false
}

// A variable-like declaration is free of this references if it has a type annotation
// that is thisless, or if it has no type annotation and no initializer (and is thus of type any).
func isThislessVariableLikeDeclaration(_ node: Node) -> Bool {
    let typeNode = node.type
    if typeNode.exists {
        return isThislessType(typeNode)
    }
    return node.initializer.isNone
}

// A type is free of this references if it's the any, string, number, boolean, symbol, or void keyword, a string
// literal type, an array with an element type that is free of this references, or a type reference that is
// free of this references.
func isThislessType(_ node: Node) -> Bool {
    switch node.kind {
    case .anyKeyword, .unknownKeyword, .stringKeyword, .numberKeyword, .bigIntKeyword, .booleanKeyword, .symbolKeyword, .objectKeyword, .voidKeyword, .undefinedKeyword, .neverKeyword, .literalType:
        return true
    case .arrayType:
        return isThislessType(node.asArrayTypeNode.elementType)
    case .typeReference:
        return node.typeArguments.nodes.every(isThislessType)
    default:
        break
    }
    return false
}

// A function-like declaration is considered free of `this` references if it has a return type
// annotation that is free of this references and if each parameter is thisless and if
// each type parameter (if present) is thisless.
func isThislessFunctionLikeDeclaration(_ node: Node) -> Bool {
    let returnType = node.type
    return (node.kind == .constructor || returnType.exists && isThislessType(returnType)) && node.parameters.nodes.every(isThislessVariableLikeDeclaration) && node.typeParameters.nodes.every(isThislessTypeParameter)
}

// A type parameter is thisless if its constraint is thisless, or if it has no constraint. */
func isThislessTypeParameter(_ node: Node) -> Bool {
    let constraint = node.asTypeParameterDeclaration.constraint
    return constraint.isNone || isThislessType(constraint)
}

/**
 * Return whether this symbol is a member of a prototype somewhere
 * Note that this is not tracked well within the compiler, so the answer may be incorrect.
 */
func isPrototypeProperty(_ symbol: Symbol) -> Bool {
    return symbol.flags.has(.method) || symbol.checkFlags.has(.syntheticMethod)
}

func isConflictingPrivateProperty(_ prop: Symbol) -> Bool {
    // Return true for a synthetic property with multiple declarations, at least one of which is private.
    return prop.valueDeclaration.isNone && prop.checkFlags.has(.containsPrivate)
}

// Without an alias the key is just the type ID, which avoids hashing. Hashed keys have
// a nonzero high half with overwhelming probability, so the two kinds do not collide.
func getActiveMapperCacheKey(_ t: Type, _ alias: TypeAlias) -> TypeKey {
    if alias.isNone {
        return TypeKey(value: UInt64(t.raw))
    }
    var b = TypeKey()
    b.add(t)
    b.add(alias: alias)
    return b
}

func getModifiedReadonlyState(_ state: Bool, _ modifiers: MappedTypeModifiers) -> Bool {
    if modifiers.has(.includeReadonly) {
        return true
    } else if modifiers.has(.excludeReadonly) {
        return false
    }
    return state
}

func getNonDistributedTypeParameter(_ t: Type) -> Type {
    if t.flags.has(.typeParameter) && t.isDistributed {
        return t.constraint
    }
    return t
}

func isSimpleIdentifierTypeReference(_ node: Node) -> Bool {
    return node.kind == .typeReference && node.asTypeReferenceNode.typeName.kind == .identifier && node.typeArguments.isNone
}

// isHeritageTypeReference reports whether node names the class or interface
// in a heritage clause or a JSDoc @augments or @implements tag.
func isHeritageTypeReference(_ node: Node) -> Bool {
    return node.parent.kind == .heritageClause || node.parent.kind == .jsDocAugmentsTag || node.parent.kind == .jsDocImplementsTag
}

func getSymbolPath(_ symbol: Symbol) -> Text {
    if symbol.parent.exists {
        return getSymbolPath(symbol.parent) + Text(".") + symbol.name
    }
    return symbol.name
}

// Return count of starting consecutive tuple elements of the given kind(s)
func getStartElementCount(_ t: Type, _ flags: ElementFlags) -> Int {
    for (i, info) in t.elementInfos.enumerated() {
        if !info.flags.has(flags) {
            return i
        }
    }
    return t.elementInfos.count
}

// Return count of ending consecutive tuple elements of the given kind(s)
func getEndElementCount(_ t: Type, _ flags: ElementFlags) -> Int {
    var i = t.elementInfos.count
    while i > 0 {
        if !t.elementInfos[i - 1].flags.has(flags) {
            return t.elementInfos.count - i
        }
        i -= 1
    }
    return t.elementInfos.count
}

func getTotalFixedElementCount(_ t: Type) -> Int {
    return t.fixedLength + getEndElementCount(t, .fixed)
}

func isTupleType(_ t: Type) -> Bool {
    return t.objectFlags.has(.reference) && t.target.objectFlags.has(.tuple)
}

func isMutableTupleType(_ t: Type) -> Bool {
    return isTupleType(t) && !t.targetTupleType.isReadonlyTuple
}

func isGenericTupleType(_ t: Type) -> Bool {
    return isTupleType(t) && t.targetTupleType.combinedFlags.has(.variadic)
}

func isSingleElementGenericTupleType(_ t: Type) -> Bool {
    return isGenericTupleType(t) && t.targetTupleType.elementInfos.count == 1
}

func isLocalTypeAlias(_ symbol: Symbol) -> Bool {
    let declaration = symbol.declarationList.find(isTypeAlias)
    return declaration.exists && getContainingFunction(declaration).exists
}

func getTypeReferenceName(_ node: Node) -> Node {
    switch node.kind {
    case .typeReference:
        return node.asTypeReferenceNode.typeName
    case .expressionWithTypeArguments:
        // We only support expressions that are simple qualified names. For other
        // expressions this produces nil
        let expr = node.expression
        if isEntityNameExpression(expr) {
            return expr
        }
    default:
        break
    }
    return .none
}

func isUnaryTupleTypeNode(_ node: Node) -> Bool {
    return node.kind == .tupleType && node.elements.nodes.count == 1
}

func isFreshLiteralType(_ t: Type) -> Bool {
    return t.flags.has(.freshable) && t.freshType == t
}

func getStringLiteralValue(_ t: Type) -> Text {
    return t.value.text
}

func getNumberLiteralValue(_ t: Type) -> Double {
    return t.value.number
}

func getBigIntLiteralValue(_ t: Type) -> BigIntText {
    return t.value.bigInt
}

func getBooleanLiteralValue(_ t: Type) -> Bool {
    return t.value.bool
}

func isLiteralType(_ t: Type) -> Bool {
    if t.flags.has(.boolean) {
        return true
    }
    if t.flags.has(.union) {
        if t.flags.has(.enumLiteral) {
            return true
        }
        return t.types.every(isUnitType)
    }
    return isUnitType(t)
}

func isNeitherUnitTypeNorNever(_ t: Type) -> Bool {
    return !t.flags.has(.unit | .never)
}

func isUnitType(_ t: Type) -> Bool {
    return t.flags.has(.unit)
}

func isUnionWithUndefined(_ t: Type) -> Bool {
    return t.flags.has(.union) && t.types[0].flags.has(.undefined)
}

func isUnionWithNull(_ t: Type) -> Bool {
    return t.flags.has(.union) && (t.types[0].flags.has(.null) || t.types[1].flags.has(.null))
}

func isIntersectionType(_ t: Type) -> Bool {
    return t.flags.has(.intersection)
}

func isPrimitiveUnion(_ t: Type) -> Bool {
    return t.objectFlags.has(.primitiveUnion)
}

func isNotUndefinedType(_ t: Type) -> Bool {
    return !t.flags.has(.undefined)
}

func isNotNullType(_ t: Type) -> Bool {
    return !t.flags.has(.null)
}

func getConstituentCount(_ t: Type) -> Int {
    if !t.flags.has(.unionOrIntersection) || t.alias.exists {
        return 1
    } else if t.flags.has(.union) && t.origin.exists {
        return getConstituentCount(t.origin)
    }
    return getConstituentCountOfTypes(t.types)
}

func getConstituentCountOfTypes(_ types: Slice<Type>) -> Int {
    var n = 0
    for t in types {
        n += getConstituentCount(t)
    }
    return n
}

func forEachType(_ t: Type, _ f: (Type) -> Void) {
    if t.flags.has(.union) {
        for u in t.types {
            f(u)
        }
    } else {
        f(t)
    }
}

func someType(_ t: Type, _ f: (Type) -> Bool) -> Bool {
    if t.flags.has(.union) {
        return t.types.some(f)
    }
    return f(t)
}

func everyType(_ t: Type, _ f: (Type) -> Bool) -> Bool {
    if t.flags.has(.union) {
        return t.types.every(f)
    }
    return f(t)
}

func someContainedType(_ t: Type, _ f: (Type) -> Bool) -> Bool {
    if t.flags.has(.unionOrIntersection) {
        return t.types.some(f)
    }
    return f(t)
}

func everyContainedType(_ t: Type, _ f: (Type) -> Bool) -> Bool {
    if t.flags.has(.unionOrIntersection) {
        return t.types.every(f)
    }
    return f(t)
}

func containsType(_ types: Slice<Type>, _ t: Type) -> Bool {
    let (_, ok) = types.binarySearch(t, compareTypes)
    return ok
}

func insertType(_ types: Slice<Type>, _ t: Type) -> (Slice<Type>, Bool) {
    if case let (i, ok) = types.binarySearch(t, compareTypes), !ok {
        return (types.inserting(t, at: i), true)
    }
    return (types, false)
}

func countTypes(_ t: Type) -> Int {
    if t.flags.has(.union) {
        return t.types.count
    } else if t.flags.has(.never) {
        return 0
    }
    return 1
}

func compareTypeIds(_ t1: Type, _ t2: Type) -> Int {
    return t1.id - t2.id
}

func isInvalidComputedPropertyName(_ node: Node) -> Bool {
    return (node.parent.parent.kind == .typeLiteral || node.parent.parent.isClassLike || node.parent.parent.kind == .interfaceDeclaration) && node.expression.kind == .binaryExpression && node.expression.asBinaryExpression.operatorToken.kind == .inKeyword && !isAccessor(node.parent)
}

func getIndexNodeForAccessExpression(_ accessNode: Node) -> Node {
    switch accessNode.kind {
    case .elementAccessExpression:
        return accessNode.asElementAccessExpression.argumentExpression
    case .indexedAccessType:
        return accessNode.asIndexedAccessTypeNode.indexType
    case .computedPropertyName:
        return accessNode.expression
    default:
        break
    }
    return accessNode
}

func indexTypeLessThan(_ indexType: Type, _ limit: Int) -> Bool {
    return everyType(indexType, { (t: Type) -> Bool in
        if t.flags.has(.stringOrNumberLiteral) {
            let propName = getPropertyNameFromType(t)
            if isNumericName(propName) {
                let index = Double(javaScript: propName)
                return index >= 0 && index < Double(limit)
            }
        }
        return false
    })
}

// repeatsInBaseConstraintWalk reports whether the candidate type shares a
// recursion identity with a frame on stack and has an equal or higher type ID.
// Type IDs are assigned in creation order: expanding instantiations
// (Foo<T> -> Foo<Foo<T>>) create types with higher IDs, while walking into
// component types with the same identity, such as the object type of an
// indexed access (T["a"]["a"] -> T["a"]), moves to lower IDs and terminates.
func repeatsInBaseConstraintWalk(_ identity: Entity, _ id: Int, _ stack: [BaseConstraintFrame]) -> Bool {
    for f in stack {
        if f.identity == identity && id >= f.id {
            return true
        }
    }
    return false
}

func isConstEnumObjectType(_ t: Type) -> Bool {
    return t.objectFlags.has(.anonymous) && t.symbol.exists && isConstEnumSymbol(t.symbol)
}

func isConstEnumSymbol(_ symbol: Symbol) -> Bool {
    return symbol.flags.has(.constEnum)
}

func compareTypesEqual(_ s: Type, _ t: Type) -> Ternary {
    if s == t {
        return .true
    }
    return .false
}

func hasRestParameter(_ signature: Node) -> Bool {
    let last = signature.parameters.nodes.last
    return last.exists && isRestParameter(last)
}

func isRestParameter(_ param: Node) -> Bool {
    return param.asParameterDeclaration.dotDotDotToken.exists
}

func getNameFromIndexInfo(_ info: IndexInfo) -> Text {
    if info.declaration.exists {
        return declarationNameToString(info.declaration.parameters.nodes[0].name)
    }
    return Text("x")
}

func isExportOrExportExpression(_ location: Node) -> Bool {
    return findAncestor(location, { (n: Node) -> Bool in
        let parent = n.parent
        if parent.exists {
            if parent.kind == .exportAssignment {
                return parent.expression == n && isEntityNameExpression(n)
            }
            if parent.kind == .exportSpecifier {
                return parent.asExportSpecifier.name == n || parent.propertyName == n
            }
        }
        return false
    }).exists
}

func shouldMarkIdentifierAliasReferenced(_ node: Node) -> Bool {
    let parent = node.parent
    if parent.exists {
        // A property access expression LHS? checkPropertyAccessExpression will handle that.
        if parent.kind == .propertyAccessExpression && parent.expression == node {
            return false
        }
        // Next two check for an identifier inside a type only export.
        if parent.kind == .exportSpecifier && parent.isTypeOnly {
            return false
        }
        if parent.parent.exists {
            let greatGrandparent = parent.parent.parent
            if greatGrandparent.exists && greatGrandparent.kind == .exportDeclaration && greatGrandparent.isTypeOnly {
                return false
            }
        }
    }
    return true
}

func isInternalModuleImportEqualsDeclaration(_ node: Node) -> Bool {
    return node.kind == .importEqualsDeclaration && node.asImportEqualsDeclaration.moduleReference.kind != .externalModuleReference
}

func isPartOfImportEqualsModuleReference(_ location: Node) -> Bool {
    let importEquals = findAncestorKind(location, .importEqualsDeclaration)
    if importEquals.isNone {
        return false
    }
    var node = location
    while node.exists && node != importEquals {
        if node == importEquals.asImportEqualsDeclaration.moduleReference {
            return true
        }
        node = node.parent
    }
    return false
}

func getEntityNameFromTypeNode(_ node: Node) -> Node {
    switch node.kind {
    case .typeReference:
        return node.asTypeReferenceNode.typeName
    case .expressionWithTypeArguments:
        if isEntityNameExpression(node.expression) {
            return node.expression
        }
        return .none
    // These aren't valid TypeNodes, but we treat them as such because of `isPartOfTypeNode`, which returns `true` for things that aren't `TypeNode`s.
    case .identifier, .qualifiedName:
        return node
    default:
        break
    }
    return .none
}

func getMappedTypeModifiers(_ t: Type) -> MappedTypeModifiers {
    let declaration = t.declaration
    var modifiers: MappedTypeModifiers = .none
    if declaration.readonlyToken.exists {
        modifiers |= declaration.readonlyToken.kind == .minusToken ? .excludeReadonly : .includeReadonly
    }
    if declaration.questionToken.exists {
        modifiers |= declaration.questionToken.kind == .minusToken ? .excludeOptional : .includeOptional
    }
    return modifiers
}

// Return -1, 0, or 1, where -1 means optionality is stripped (i.e. -?), 0 means optionality is unchanged, and 1 means
// optionality is added (i.e. +?).
func getMappedTypeOptionality(_ t: Type) -> Int {
    let modifiers = getMappedTypeModifiers(t)
    if modifiers.has(.excludeOptional) {
        return -1
    } else if modifiers.has(.includeOptional) {
        return 1
    }
    return 0
}

func isPartialMappedType(_ t: Type) -> Bool {
    return t.objectFlags.has(.mapped) && getMappedTypeModifiers(t).has(.includeOptional)
}

func applyStringMapping(_ symbol: Symbol, _ str: Text) -> Text {
    switch intrinsicTypeKinds[symbol.name] {
    case .uppercase:
        return str.javaScriptUppercased
    case .lowercase:
        return str.javaScriptLowercased
    case .capitalize:
        let size = str.isEmpty ? 0 : str.decodedValue(at: 0).size
        return str.prefix(size).javaScriptUppercased + str.dropFirst(size)
    case .uncapitalize:
        let size = str.isEmpty ? 0 : str.decodedValue(at: 0).size
        return str.prefix(size).javaScriptLowercased + str.dropFirst(size)
    default:
        break
    }
    return str
}

func isSpreadArgument(_ arg: Node) -> Bool {
    return arg.kind == .spreadElement || arg.kind == .syntheticExpression && arg.asSyntheticExpression.isSpread
}

func isZeroBigInt(_ t: Type) -> Bool {
    return getBigIntLiteralValue(t) == BigIntText()
}
