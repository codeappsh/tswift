extension Checker {
    /// How deep in writing types as text it stops reporting problems.
    static let maxSerializationLevel = 2

    func initialize(_ program: Program!) {
        self.program = program
        compilerOptions = program.options
        files = program.sourceFiles
        fileIndexMap = createFileIndexMap(files)
        languageVersion = compilerOptions.getEmitScriptTarget()
        moduleKind = compilerOptions.getEmitModuleKind()
        moduleResolutionKind = compilerOptions.getModuleResolutionKind()
        legacyDecorators = compilerOptions.experimentalDecorators == .true
        emitStandardClassFields = compilerOptions.getEmitStandardClassFields()
        strictNullChecks = compilerOptions.getStrictOptionValue(compilerOptions.strictNullChecks)
        strictFunctionTypes = compilerOptions.getStrictOptionValue(compilerOptions.strictFunctionTypes)
        strictBindCallApply = compilerOptions.getStrictOptionValue(compilerOptions.strictBindCallApply)
        strictPropertyInitialization = compilerOptions.getStrictOptionValue(compilerOptions.strictPropertyInitialization)
        strictBuiltinIteratorReturn = compilerOptions.getStrictOptionValue(compilerOptions.strictBuiltinIteratorReturn)
        noImplicitAny = compilerOptions.getStrictOptionValue(compilerOptions.noImplicitAny)
        noImplicitThis = compilerOptions.getStrictOptionValue(compilerOptions.noImplicitThis)
        useUnknownInCatchVariables = compilerOptions.getStrictOptionValue(compilerOptions.useUnknownInCatchVariables)
        exactOptionalPropertyTypes = compilerOptions.exactOptionalPropertyTypes == .true
        canCollectSymbolAliasAccessibilityData = compilerOptions.verbatimModuleSyntax.isFalseOrUnknown
        arrayVariances = .of(.covariant)
        globals = SymbolTable.make()
        quotedNames = Map<Text, Text>.make()
        stringLiteralTypes = Map<Text, Type>.make()
        numberLiteralTypes = Map<Double, Type>.make()
        bigintLiteralTypes = Map<BigIntText, Type>.make()
        enumLiteralTypes = Map<EnumLiteralKey, Type>.make()
        enumNaNLiteralTypes = Map<Symbol, Type>.make()
        indexedAccessTypes = Map<TypeKey, Type>.make()
        templateLiteralTypes = Map<TypeKey, Type>.make()
        stringMappingTypes = Map<StringMappingKey, Type>.make()
        genericNames = Map<Type, UInt32>.make()
        uniqueESSymbolTypes = Map<Symbol, Type>.make()
        thisExpandoKinds = Map<Symbol, ThisAssignmentDeclarationKind>.make()
        thisExpandoLocations = Map<Symbol, Node>.make()
        subtypeReductionCache = Map<TypeKey, Slice<Type>>.make()
        cachedTypes = Map<CachedTypeKey, Type>.make()
        cachedSignatures = Map<CachedSignatureKey, Signature>.make()
        undefinedProperties = Map<Symbol, Symbol>.make()
        narrowedTypes = Map<NarrowedTypeKey, Type>.make()
        assignmentReducedTypes = Map<AssignmentReducedKey, Type>.make()
        discriminatedContextualTypes = Map<DiscriminatedContextualTypeKey, Type>.make()
        instantiationExpressionTypes = Map<InstantiationExpressionKey, Type>.make()
        substitutionTypes = Map<SubstitutionTypeKey, Type>.make()
        reverseMappedCache = Map<ReverseMappedTypeKey, Type>.make()
        reverseHomomorphicMappedCache = Map<ReverseMappedTypeKey, Type>.make()
        iterationTypesCache = Table<IterationTypesKey, IterationTypes>.make()
        undefinedSymbol = newSymbol(.property, Text("undefined"))
        argumentsSymbol = newSymbol(.property, Text("arguments"))
        requireSymbol = newSymbol(.property, SymbolName.require)
        unknownSymbol = newSymbol(.property, Text("unknown"))
        unresolvedSymbols = Map<Text, Symbol>.make()
        errorTypes = Map<TypeKey, Type>.make()
        moduleSymbols = Map<Node, Symbol>.make()
        globalThisSymbol = newSymbolEx(.module, Text("globalThis"), .readonly)
        globalThisSymbol.exports = globals
        globals.set(globalThisSymbol.name, globalThisSymbol)
        tupleTypes = Map<TypeKey, Type>.make()
        unionTypes = Map<TypeKey, Type>.make()
        unionOfUnionTypes = Map<UnionOfUnionKey, Type>.make()
        intersectionTypes = Map<TypeKey, Type>.make()
        propertiesTypes = Map<PropertiesTypesKey, Type>.make()
        patternForType = Map<Type, Node>.make()
        contextFreeTypes = Map<Node, Type>.make()
        anyType = newIntrinsicType(.any, Text("any"))
        autoType = newIntrinsicTypeEx(.any, Text("any"), .nonInferrableType)
        wildcardType = newIntrinsicType(.any, Text("any"))
        blockedStringType = newIntrinsicType(.any, Text("any"))
        errorType = newIntrinsicType(.any, Text("error"))
        unresolvedType = newIntrinsicType(.any, Text("unresolved"))
        nonInferrableAnyType = newIntrinsicTypeEx(.any, Text("any"), .containsWideningType)
        intrinsicMarkerType = newIntrinsicType(.any, Text("intrinsic"))
        unknownType = newIntrinsicType(.unknown, Text("unknown"))
        undefinedType = newIntrinsicType(.undefined, Text("undefined"))
        undefinedWideningType = createWideningType(undefinedType)
        missingType = newIntrinsicType(.undefined, Text("undefined"))
        undefinedOrMissingType = exactOptionalPropertyTypes ? missingType : undefinedType
        optionalType = newIntrinsicType(.undefined, Text("undefined"))
        nullType = newIntrinsicType(.null, Text("null"))
        nullWideningType = createWideningType(nullType)
        stringType = newIntrinsicType(.string, Text("string"))
        numberType = newIntrinsicType(.number, Text("number"))
        bigintType = newIntrinsicType(.bigInt, Text("bigint"))
        regularFalseType = newLiteralType(.booleanLiteral, .bool(false), .none)
        falseType = newLiteralType(.booleanLiteral, .bool(false), regularFalseType)
        regularFalseType.freshType = falseType
        falseType.freshType = falseType
        regularTrueType = newLiteralType(.booleanLiteral, .bool(true), .none)
        trueType = newLiteralType(.booleanLiteral, .bool(true), regularTrueType)
        regularTrueType.freshType = trueType
        trueType.freshType = trueType
        booleanType = getUnionType(.of(regularFalseType, regularTrueType))
        esSymbolType = newIntrinsicType(.esSymbol, Text("symbol"))
        voidType = newIntrinsicType(.void, Text("void"))
        neverType = newIntrinsicType(.never, Text("never"))
        silentNeverType = newIntrinsicTypeEx(.never, Text("never"), .nonInferrableType)
        implicitNeverType = newIntrinsicType(.never, Text("never"))
        unreachableNeverType = newIntrinsicType(.never, Text("never"))
        nonPrimitiveType = newIntrinsicType(.nonPrimitive, Text("object"))
        stringOrNumberType = getUnionType(.of(stringType, numberType))
        stringNumberSymbolType = getUnionType(.of(stringType, numberType, esSymbolType))
        numberOrBigIntType = getUnionType(.of(numberType, bigintType))
        numericStringType = getTemplateLiteralType(.of(Text.none, Text.none), .of(numberType))  // The `${number}` type
        templateConstraintType = getUnionType(Slice<Type>([stringType, numberType, booleanType, bigintType, nullType, undefinedType]))
        uniqueLiteralType = newIntrinsicType(.never, Text("never"))  // Special `never` flagged by union reduction to behave as a literal
        uniqueLiteralMapper = Mapper.function(.getUniqueLiteralTypeForTypeParameter)
        reportUnreliableMapper = Mapper.function(.reportUnreliableWorker)
        reportUnmeasurableMapper = Mapper.function(.reportUnmeasurableWorker)
        restrictiveMapper = Mapper.function(.restrictiveMapperWorker)
        permissiveMapper = Mapper.function(.permissiveMapperWorker)
        emptyObjectType = newAnonymousType(.none, .none, .none, .none, .none)
        emptyJsxObjectType = newAnonymousType(.none, .none, .none, .none, .none)
        emptyFreshJsxObjectType = newAnonymousType(.none, .none, .none, .none, .none)
        emptyTypeLiteralType = newAnonymousType(newSymbol(.typeLiteral, SymbolName.type), .none, .none, .none, .none)
        unknownEmptyObjectType = newAnonymousType(.none, .none, .none, .none, .none)
        unknownUnionType = createUnknownUnionType()
        emptyGenericType = newAnonymousType(.none, .none, .none, .none, .none)
        emptyGenericType.instantiations = Map<TypeKey, Type>.make()
        anyFunctionType = newAnonymousType(.none, .none, .none, .none, .none)
        anyFunctionType.objectFlags |= .nonInferrableType
        noConstraintType = newAnonymousType(.none, .none, .none, .none, .none)
        circularConstraintType = newAnonymousType(.none, .none, .none, .none, .none)
        resolvingDefaultType = newAnonymousType(.none, .none, .none, .none, .none)
        markerSuperType = newTypeParameter(.none)
        markerSubType = newTypeParameter(.none)
        markerSubType.constraint = markerSuperType
        markerOtherType = newTypeParameter(.none)
        markerSuperTypeForCheck = newTypeParameter(.none)
        markerSubTypeForCheck = newTypeParameter(.none)
        markerSubTypeForCheck.constraint = markerSuperTypeForCheck
        noTypePredicate = TypePredicate.make(kind: .identifier, parameterIndex: 0, parameterName: Text("<<unresolved>>"), type: anyType)
        anySignature = newSignature(.none, .none, .none, .none, .none, anyType, .none, 0)
        unknownSignature = newSignature(.none, .none, .none, .none, .none, errorType, .none, 0)
        resolvingSignature = newSignature(.none, .none, .none, .none, .none, anyType, .none, 0)
        silentNeverSignature = newSignature(.none, .none, .none, .none, .none, silentNeverType, .none, 0)
        cachedArgumentsReferenced = Map<Node, Bool>.make()
        enumNumberIndexInfo = IndexInfo.make(keyType: numberType, valueType: stringType, isReadonly: true)
        anyBaseTypeIndexInfo = IndexInfo.make(keyType: stringType, valueType: anyType, isReadonly: false)
        emptyStringType = getStringLiteralType(Text.none)
        zeroType = getNumberLiteralType(0)
        zeroBigIntType = getBigIntLiteralType(BigIntText())
        typeofType = getUnionType(typeofNEFacts.keys.sorted().mapped(getStringLiteralType))
        flowLoopCache = Map<FlowLoopKey, Type>.make()
        flowNodeReachable = Map<FlowNode, Bool>.make()
        flowNodePostSuper = Map<FlowNode, Bool>.make()
        yieldExpressions = Map<Node, Slice<Node>>.make()
        subtypeRelation = Relation()
        strictSubtypeRelation = Relation()
        assignableRelation = Relation()
        comparableRelation = Relation()
        identityRelation = Relation()
        enumRelation = Map<EnumRelationKey, RelationComparisonResult>.make()
        moduleImportAttributesTypes = Map<Symbol, Type>.make()
        getGlobalESSymbolType = getGlobalTypeResolver(Text("Symbol"), 0, false)
        getGlobalBigIntType = getGlobalTypeResolver(Text("BigInt"), 0, false)
        getGlobalImportMetaType = getGlobalTypeResolver(Text("ImportMeta"), 0, true)
        getGlobalImportAttributesType = getGlobalTypeResolver(Text("ImportAttributes"), 0, false)
        getGlobalImportAttributesTypeChecked = getGlobalTypeResolver(Text("ImportAttributes"), 0, true)
        getGlobalNonNullableTypeAliasOrNil = getGlobalTypeAliasResolver(Text("NonNullable"), 1, false)
        getGlobalExtractSymbol = getGlobalTypeAliasResolver(Text("Extract"), 2, true)
        getGlobalDisposableType = getGlobalTypeResolver(Text("Disposable"), 0, true)
        getGlobalAsyncDisposableType = getGlobalTypeResolver(Text("AsyncDisposable"), 0, true)
        getGlobalAwaitedSymbol = getGlobalTypeAliasResolver(Text("Awaited"), 1, true)
        getGlobalAwaitedSymbolOrNil = getGlobalTypeAliasResolver(Text("Awaited"), 1, false)
        getGlobalNaNSymbolOrNil = getGlobalValueSymbolResolver(Text("NaN"), false)
        getGlobalRecordSymbol = getGlobalTypeAliasResolver(Text("Record"), 2, true)
        getGlobalTemplateStringsArrayType = getGlobalTypeResolver(Text("TemplateStringsArray"), 0, true)
        getGlobalESSymbolConstructorSymbolOrNil = getGlobalValueSymbolResolver(Text("Symbol"), false)
        getGlobalESSymbolConstructorTypeSymbolOrNil = getGlobalTypeSymbolResolver(Text("SymbolConstructor"), false)
        getGlobalImportCallOptionsType = getGlobalTypeResolver(Text("ImportCallOptions"), 0, false)
        getGlobalImportCallOptionsTypeChecked = getGlobalTypeResolver(Text("ImportCallOptions"), 0, true)
        getGlobalPromiseType = getGlobalTypeResolver(SymbolName.promise, 1, false)
        getGlobalPromiseTypeChecked = getGlobalTypeResolver(SymbolName.promise, 1, true)
        getGlobalPromiseLikeType = getGlobalTypeResolver(Text("PromiseLike"), 1, true)
        getGlobalAbstractModuleSourceType = getGlobalTypeResolver(Text("AbstractModuleSource"), 0, true)
        getGlobalPromiseConstructorSymbol = getGlobalValueSymbolResolver(SymbolName.promise, true)
        getGlobalPromiseConstructorSymbolOrNil = getGlobalValueSymbolResolver(SymbolName.promise, false)
        getGlobalOmitSymbol = getGlobalTypeAliasResolver(Text("Omit"), 2, true)
        getGlobalNoInferSymbolOrNil = getGlobalTypeAliasResolver(Text("NoInfer"), 1, false)
        getGlobalIteratorType = getGlobalTypeResolver(Text("Iterator"), 3, false)
        getGlobalIterableType = getGlobalTypeResolver(Text("Iterable"), 3, false)
        getGlobalIterableTypeChecked = getGlobalTypeResolver(Text("Iterable"), 3, true)
        getGlobalIterableIteratorType = getGlobalTypeResolver(Text("IterableIterator"), 3, false)
        getGlobalIterableIteratorTypeChecked = getGlobalTypeResolver(Text("IterableIterator"), 3, true)
        getGlobalIteratorObjectType = getGlobalTypeResolver(Text("IteratorObject"), 3, false)
        getGlobalGeneratorType = getGlobalTypeResolver(Text("Generator"), 3, false)
        getGlobalAsyncIteratorType = getGlobalTypeResolver(Text("AsyncIterator"), 3, false)
        getGlobalAsyncIterableType = getGlobalTypeResolver(Text("AsyncIterable"), 3, false)
        getGlobalAsyncIterableTypeChecked = getGlobalTypeResolver(Text("AsyncIterable"), 3, true)
        getGlobalAsyncIterableIteratorType = getGlobalTypeResolver(Text("AsyncIterableIterator"), 3, false)
        getGlobalAsyncIterableIteratorTypeChecked = getGlobalTypeResolver(Text("AsyncIterableIterator"), 3, true)
        getGlobalAsyncIteratorObjectType = getGlobalTypeResolver(Text("AsyncIteratorObject"), 3, false)
        getGlobalAsyncGeneratorType = getGlobalTypeResolver(Text("AsyncGenerator"), 3, false)
        getGlobalIteratorYieldResultType = getGlobalTypeResolver(Text("IteratorYieldResult"), 1, false)
        getGlobalIteratorReturnResultType = getGlobalTypeResolver(Text("IteratorReturnResult"), 1, false)
        getGlobalTypedPropertyDescriptorType = getGlobalTypeResolver(Text("TypedPropertyDescriptor"), 1, true)
        getGlobalClassDecoratorContextType = getGlobalTypeResolver(Text("ClassDecoratorContext"), 1, true)
        getGlobalClassMethodDecoratorContextType = getGlobalTypeResolver(Text("ClassMethodDecoratorContext"), 2, true)
        getGlobalClassGetterDecoratorContextType = getGlobalTypeResolver(Text("ClassGetterDecoratorContext"), 2, true)
        getGlobalClassSetterDecoratorContextType = getGlobalTypeResolver(Text("ClassSetterDecoratorContext"), 2, true)
        getGlobalClassAccessorDecoratorContextType = getGlobalTypeResolver(Text("ClassAccessorDecoratorContext"), 2, true)
        getGlobalClassAccessorDecoratorTargetType = getGlobalTypeResolver(Text("ClassAccessorDecoratorTarget"), 2, true)
        getGlobalClassAccessorDecoratorResultType = getGlobalTypeResolver(Text("ClassAccessorDecoratorResult"), 2, true)
        getGlobalClassFieldDecoratorContextType = getGlobalTypeResolver(Text("ClassFieldDecoratorContext"), 2, true)
        initializeIterationResolvers()
        initializeChecker()
    }

    func reportUnreliableWorker(_ t: Type) -> Type {
        if t == markerSuperType || t == markerSubType || t == markerOtherType {
            reliabilityFlags |= .reportsUnreliable
        }
        return t
    }

    func reportUnmeasurableWorker(_ t: Type) -> Type {
        if t == markerSuperType || t == markerSubType || t == markerOtherType {
            reliabilityFlags |= .reportsUnmeasurable
        }
        return t
    }

    // Resolve to the global class or interface by the given name and arity, or emptyObjectType/emptyGenericType otherwise
    func getGlobalTypeResolver(_ name: Text, _ arity: Int, _ reportErrors: Bool) -> () -> Type {
        return memoize({ [self] in getGlobalType(name, arity, reportErrors) })
    }

    // Resolve to the global type alias symbol by the given name and arity, or nil otherwise
    func getGlobalTypeAliasResolver(_ name: Text, _ arity: Int, _ reportErrors: Bool) -> () -> Symbol {
        return memoize({ [self] in getGlobalTypeAliasSymbol(name, arity, reportErrors) })
    }

    // Resolve to the global value symbol by the given name, or nil otherwise
    func getGlobalValueSymbolResolver(_ name: Text, _ reportErrors: Bool) -> () -> Symbol {
        return memoize({ [self] in getGlobalSymbol(name, .value, reportErrors ? .cannot_find_global_value_0 : nil) })
    }

    func getGlobalTypeSymbolResolver(_ name: Text, _ reportErrors: Bool) -> () -> Symbol {
        return memoize({ [self] in getGlobalSymbol(name, .type, reportErrors ? .cannot_find_global_type_0 : nil) })
    }

    func getGlobalTypesResolver(_ names: Slice<Text>, _ arity: Int, _ reportErrors: Bool) -> () -> Slice<Type> {
        return memoize({ [self] in names.mapped({ name in getGlobalType(name, arity, reportErrors) }) })
    }

    func getGlobalTypeAliasSymbol(_ name: Text, _ arity: Int, _ reportErrors: Bool) -> Symbol {
        let symbol = getGlobalSymbol(name, .typeAlias, reportErrors ? .cannot_find_global_type_0 : nil)
        if symbol.isNone {
            return .none
        }
        // Resolve the declared type of the symbol. This resolves type parameters for the type alias so that we can check arity.
        getDeclaredTypeOfSymbol(symbol)
        if typeAliasLinks.get(symbol).typeParameters.count != arity {
            if reportErrors {
                let decl = symbol.declarationList.find({ $0.kind == .typeAliasDeclaration })
                error(decl, .global_type_0_must_have_1_type_parameter_s, [.string(symbolName(symbol)), .number(arity)])
            }
            return .none
        }
        return symbol
    }

    func getTypeAliasTypeParameters(_ symbol: Symbol) -> Slice<Type> {
        if !symbol.flags.has(.typeAlias) {
            fatalError("Attempted to fetch type alias parameters for non-type-alias symbol")
        }
        getDeclaredTypeOfSymbol(symbol)
        return typeAliasLinks.get(symbol).typeParameters
    }

    func getGlobalType(_ name: Text, _ arity: Int, _ reportErrors: Bool) -> Type {
        let symbol = getGlobalSymbol(name, .type, reportErrors ? .cannot_find_global_type_0 : nil)
        if symbol.exists {
            if symbol.flags.has(.class | .interface) {
                let t = getDeclaredTypeOfSymbol(symbol)
                if t.typeParameters.count == arity {
                    return t
                }
                if reportErrors {
                    error(getGlobalTypeDeclaration(symbol), .global_type_0_must_have_1_type_parameter_s, [.string(symbolName(symbol)), .number(arity)])
                }
            } else if reportErrors {
                error(getGlobalTypeDeclaration(symbol), .global_type_0_must_be_a_class_or_interface_type, [.string(symbolName(symbol))])
            }
        }
        if arity != 0 {
            return emptyGenericType
        }
        return emptyObjectType
    }

    func getGlobalSymbol(_ name: Text, _ meaning: SymbolFlags, _ diagnostic: Message!) -> Symbol {
        // Don't track references for global symbols anyway, so value if `isReference` is arbitrary
        return resolveName(.none, name, meaning, diagnostic, false, false)
    }

    func isPrimitiveOrObjectOrEmptyType(_ t: Type) -> Bool {
        return t.flags.has(.primitive | .nonPrimitive) || isEmptyAnonymousObjectType(t)
    }

    func containsMissingType(_ t: Type) -> Bool {
        return t == missingType || t.flags.has(.union) && t.types[0] == missingType
    }

    func initializeIterationResolvers() {
        syncIterationTypesResolver = IterationTypesResolver(iteratorSymbolName: Text("iterator"), getGlobalIteratorType: getGlobalIteratorType, getGlobalIterableType: getGlobalIterableType, getGlobalIterableTypeChecked: getGlobalIterableTypeChecked, getGlobalIterableIteratorType: getGlobalIterableIteratorType, getGlobalIterableIteratorTypeChecked: getGlobalIterableIteratorTypeChecked, getGlobalIteratorObjectType: getGlobalIteratorObjectType, getGlobalGeneratorType: getGlobalGeneratorType, getGlobalBuiltinIteratorTypes: getGlobalTypesResolver(.of(Text("ArrayIterator"), Text("MapIterator"), Text("SetIterator"), Text("StringIterator")), 1, false), resolveIterationType: { (t: Type, errorNode: Node) -> Type in t }, mustHaveANextMethodDiagnostic: .an_iterator_must_have_a_next_method, mustBeAMethodDiagnostic: .the_0_property_of_an_iterator_must_be_a_method, mustHaveAValueDiagnostic: .the_type_returned_by_the_0_method_of_an_iterator_must_have_a_value_property)
        asyncIterationTypesResolver = IterationTypesResolver(iteratorSymbolName: Text("asyncIterator"), getGlobalIteratorType: getGlobalAsyncIteratorType, getGlobalIterableType: getGlobalAsyncIterableType, getGlobalIterableTypeChecked: getGlobalAsyncIterableTypeChecked, getGlobalIterableIteratorType: getGlobalAsyncIterableIteratorType, getGlobalIterableIteratorTypeChecked: getGlobalAsyncIterableIteratorTypeChecked, getGlobalIteratorObjectType: getGlobalAsyncIteratorObjectType, getGlobalGeneratorType: getGlobalAsyncGeneratorType, getGlobalBuiltinIteratorTypes: getGlobalTypesResolver(.of(Text("ReadableStreamAsyncIterator")), 1, false), resolveIterationType: { (t: Type, errorNode: Node) -> Type in self.getAwaitedTypeEx(t, errorNode, .type_of_await_operand_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member) }, mustHaveANextMethodDiagnostic: .an_async_iterator_must_have_a_next_method, mustBeAMethodDiagnostic: .the_0_property_of_an_async_iterator_must_be_a_method, mustHaveAValueDiagnostic: .the_type_returned_by_the_0_method_of_an_async_iterator_must_be_a_promise_for_a_type_with_a_value_property)
    }

    func initializeChecker() {
        // Initialize global symbol table
        var ambientModuleSymbols: Slice<Symbol> = .none
        var augmentations = Slice<Slice<Node>>(capacity: files.count)
        for file in files {
            if !isExternalOrCommonJSModule(file) {
                // It is an error for a non-external-module (i.e. script) to declare its own `globalThis`.
                if case let fileGlobalThisSymbol = file.locals[Text("globalThis")], fileGlobalThisSymbol.exists {
                    for d in fileGlobalThisSymbol.declarationList {
                        addDiagnostic(newDiagnosticForNode(d, .declaration_name_conflicts_with_built_in_global_identifier_0, [.string(Text("globalThis"))]))
                    }
                }
                for (_, symbol) in file.locals {
                    // We defer merging of global ambient module declarations since they may require other global symbols
                    // and types to be resolved. See https://github.com/microsoft/TypeScript/tsc/issues/2953.
                    if symbol.flags.has(.module) && isAmbientModuleSymbolName(symbol.name) {
                        ambientModuleSymbols.append(symbol)
                    } else {
                        mergeGlobalSymbol(symbol)
                    }
                }
            }
            for module in file.file.patternModules {
                patternAmbientModules.append(.make(pattern: ModuleNamePattern(text: module.pattern), symbol: module.symbol))
            }
            augmentations.append(file.moduleAugmentations)
            // Another checker may be binding the file right now, but only one that has no such exports.
            if file.file.isBound && file.symbol.exists {
                // Merge in UMD exports with first-in-wins semantics (see #9771)
                for (name, symbol) in file.globalExports {
                    if case let (_, ok) = globals.lookup(name), !ok {
                        globals.set(name, symbol)
                    }
                }
            }
        }
        // We do global augmentations separately from module augmentations (and before creating global types) because they
        //  1. Affect global types. We won't have the correct global types until global augmentations are merged. Also,
        //  2. Module augmentation instantiation requires creating the type of a module, which, in turn, can require
        //       checking for an export or property on the module (if export=) which, in turn, can fall back to the
        //       apparent type of the module - either globalObjectType or globalFunctionType - which wouldn't exist if we
        //       did module augmentations prior to finalizing the global types.
        for list in augmentations {
            for augmentation in list {
                // Merge 'global' module augmentations. This needs to be done after global symbol table is initialized to
                // make sure that all ambient modules are indexed
                if isGlobalScopeAugmentation(augmentation.parent) {
                    mergeModuleAugmentation(augmentation)
                }
            }
        }
        addUndefinedToGlobalsOrErrorOnRedeclaration()
        valueSymbolLinks.get(undefinedSymbol).resolvedType = undefinedWideningType
        valueSymbolLinks.get(argumentsSymbol).resolvedType = getGlobalType(Text("IArguments"), 0, true)
        valueSymbolLinks.get(unknownSymbol).resolvedType = errorType
        valueSymbolLinks.get(globalThisSymbol).resolvedType = newObjectType(.anonymous, globalThisSymbol)
        // Initialize special types
        globalArrayType = getGlobalType(Text("Array"), 1, true)
        globalObjectType = getGlobalType(SymbolName.objectClass, 0, true)
        globalFunctionType = getGlobalType(Text("Function"), 0, true)
        globalCallableFunctionType = getGlobalStrictFunctionType(Text("CallableFunction"))
        globalNewableFunctionType = getGlobalStrictFunctionType(Text("NewableFunction"))
        globalStringType = getGlobalType(Text("String"), 0, true)
        globalNumberType = getGlobalType(Text("Number"), 0, true)
        globalBooleanType = getGlobalType(Text("Boolean"), 0, true)
        globalRegExpType = getGlobalType(Text("RegExp"), 0, true)
        anyArrayType = createArrayType(anyType)
        autoArrayType = createArrayType(autoType)
        if autoArrayType == emptyObjectType {
            // autoArrayType is used as a marker, so even if global Array type is not defined, it needs to be a unique type
            autoArrayType = newAnonymousType(.none, .none, .none, .none, .none)
        }
        globalReadonlyArrayType = getGlobalType(Text("ReadonlyArray"), 1, false)
        if globalReadonlyArrayType == emptyGenericType {
            globalReadonlyArrayType = globalArrayType
        }
        anyReadonlyArrayType = createTypeFromGenericGlobalType(globalReadonlyArrayType, .of(anyType))
        globalThisType = getGlobalType(Text("ThisType"), 1, false)
        // Now merge global ambient module declarations
        for symbol in ambientModuleSymbols {
            mergeGlobalSymbol(symbol)
        }
        mergePatternAmbientModules()
        // merge _nonglobal_ module augmentations.
        // this needs to be done after global symbol table is initialized to make sure that all ambient modules are indexed
        for list in augmentations {
            for augmentation in list {
                if !isGlobalScopeAugmentation(augmentation.parent) {
                    mergeModuleAugmentation(augmentation)
                }
            }
        }
    }

    func mergeGlobalSymbol(_ symbol: Symbol) {
        let globalSymbol = globals[symbol.name]
        var merged: Symbol = .none
        if globalSymbol.exists {
            merged = mergeSymbol(globalSymbol, symbol, false)
        } else {
            merged = getMergedSymbol(symbol)
        }
        globals.set(symbol.name, merged)
    }

    // Pattern ambient modules are merged together if they have the same pattern and identical import attributes type.
    func mergePatternAmbientModules() {
        let groupsByPattern = Map<Text, Slice<Int>>.make()
        var grouped = Slice<PatternAmbientModule>(capacity: patternAmbientModules.count)
        for module in patternAmbientModules {
            let attributesType = getTypeOfModuleImportAttributes(module.symbol)
            var groupIndex = -1
            for index in groupsByPattern[module.pattern.text] {
                if isTypeIdenticalTo(attributesType, getTypeOfModuleImportAttributes(grouped[index].symbol)) {
                    groupIndex = index
                    break
                }
            }
            if groupIndex == -1 {
                groupsByPattern[module.pattern.text].append(grouped.count)
                grouped.append(PatternAmbientModule.make(pattern: module.pattern, symbol: module.symbol))
            } else {
                grouped[groupIndex].symbol = mergeSymbol(grouped[groupIndex].symbol, module.symbol, false)
            }
        }
        for module in patternAmbientModules {
            if case let (_, ok) = globals.lookup(module.symbol.name), ok {
                globals.set(module.symbol.name, getMergedSymbol(module.symbol))
            }
        }
        patternAmbientModules = grouped
    }

    func mergeModuleAugmentation(_ moduleName: Node) {
        let moduleNode = moduleName.parent
        let moduleAugmentation = moduleNode.asModuleDeclaration
        if moduleAugmentation.symbol.declarationList[0] != moduleNode {
            // this is a combined symbol for multiple augmentations within the same file.
            // its symbol already has accumulated information for all declarations
            // so we need to add it just once - do the work only for first declaration
            return
        }
        if isGlobalScopeAugmentation(moduleNode) {
            mergeSymbolTable(globals, moduleAugmentation.symbol.exports, false, .none)
        } else {
            // find a module that about to be augmented
            // do not validate names of augmentations that are defined in ambient context
            var moduleNotFoundError: Message!
            if !moduleName.parent.parent.flags.has(.ambient) {
                moduleNotFoundError = .invalid_module_name_in_augmentation_module_0_cannot_be_found
            }
            // We ban import attributes on module augmentation declarations.
            var mainModule = resolveExternalModuleNameWorker(moduleName, moduleName, moduleNotFoundError, false, true, .none)
            if mainModule.isNone {
                return
            }
            // obtain item referenced by 'export='
            mainModule = resolveExternalModuleSymbol(mainModule, false)
            if mainModule.flags.has(.namespace) {
                // If we're merging an augmentation to a pattern ambient module, we want to
                // perform the merge unidirectionally from the augmentation ('a.foo') to
                // the pattern ('*.foo'), so that 'getMergedSymbol()' on a.foo gives you
                // all the exports both from the pattern and from the augmentation, but
                // 'getMergedSymbol()' on *.foo only gives you exports from *.foo.
                if patternAmbientModules.some({ module in mainModule == getMergedSymbol(module.symbol) }) {
                    let merged = mergeSymbol(moduleAugmentation.symbol, mainModule, true)
                    // moduleName will be a StringLiteral since this is not `declare global`.
                    tableForAdding(&patternAmbientModuleAugmentations).set(moduleName.text, merged)
                    tableForAdding(&patternAmbientModuleAugmentationTargets).set(moduleName.text, mainModule)
                } else {
                    if mainModule.exports[SymbolName.exportStar].exists && moduleAugmentation.symbol.exports.count != 0 {
                        // We may need to merge the module augmentation's exports into the target symbols of the resolved exports
                        let resolvedExports = getResolvedMembersOrExportsOfSymbol(mainModule, .resolvedExports)
                        for (key, value) in moduleAugmentation.symbol.exports {
                            if resolvedExports[key].exists && mainModule.exports[key].isNone {
                                mergeSymbol(resolvedExports[key], value, false)
                            }
                        }
                    }
                    mergeSymbol(mainModule, moduleAugmentation.symbol, false)
                }
            } else {
                // moduleName will be a StringLiteral since this is not `declare global`.
                error(moduleName, .cannot_augment_module_0_because_it_resolves_to_a_non_module_entity, [.string(moduleName.text)])
            }
        }
    }

    func addUndefinedToGlobalsOrErrorOnRedeclaration() {
        let name = undefinedSymbol.name
        let targetSymbol = globals[name]
        if targetSymbol.exists {
            for declaration in targetSymbol.declarationList {
                if !isTypeDeclaration(declaration) {
                    addDiagnostic(createDiagnosticForNode(declaration, .declaration_name_conflicts_with_built_in_global_identifier_0, [.string(name)]))
                }
            }
        } else {
            globals.set(name, undefinedSymbol)
        }
    }
}
