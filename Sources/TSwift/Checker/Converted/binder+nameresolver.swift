extension NameResolver {
    func resolve(_ location: Node, _ name: Text, _ meaning: SymbolFlags, _ nameNotFoundMessage: Message!, _ isUse: Bool, _ excludeGlobals: Bool) -> Symbol {
        var location = location
        var result: Symbol = .none
        var lastLocation: Node = .none
        var lastSelfReferenceLocation: Node = .none
        var propertyWithInvalidInitializer: Node = .none
        var associatedDeclarationForContainingInitializerOrBindingName: Node = .none
        var withinDeferredContext: Bool = false
        var grandparent: Node = .none
        let originalLocation = location  // needed for did-you-mean error reporting, which gathers candidates starting from the original location
        let nameIsConst = name == "const"
        loop: while location.exists {
            if nameIsConst && isConstAssertion(location) {
                // `const` in an `as const` has no symbol, but issues no error because there is no *actual* lookup of the type
                // (it refers to the constant type of the expression instead)
                return .none
            }
            if isModuleOrEnumDeclaration(location) && lastLocation.exists && location.name == lastLocation {
                // If lastLocation is the name of a namespace or enum, skip the parent since it will have is own locals that could
                // conflict.
                lastLocation = location
                location = location.parent
            }
            let isModuleAttributes = location.kind == .moduleDeclaration && location.asModuleDeclaration.attributes.exists && lastLocation == location.asModuleDeclaration.attributes
            let locals = location.locals
            // Locals of a source file are not in scope (because they get merged into the global symbol table)
            if locals.exists && !isGlobalSourceFile(location) {
                result = lookup(locals, name, meaning)
                if result.exists {
                    var useResult = true
                    if isModuleAttributes {
                        useResult = false
                    } else if location.isFunctionLike && lastLocation.exists && lastLocation != location.body {
                        // symbol lookup restrictions for function-like declarations
                        // - Type parameters of a function are in scope in the entire function declaration, including the parameter
                        //   list and return type. However, local types are only in scope in the function body.
                        // - parameters are only in the scope of function body
                        // This restriction does not apply to JSDoc comment types because they are parented
                        // at a higher level than type parameters would normally be
                        if (meaning & result.flags).has(.type) && lastLocation.kind != .jsDoc {
                            // type parameters are visible in parameter list, return type and type parameter list.
                            // Synthetic fake scopes are added for signatures so type parameters are accessible from them.
                            useResult = result.flags.has(.typeParameter) && (lastLocation.flags.has(.synthesized) || lastLocation == location.type || lastLocation.kind == .parameter || lastLocation.kind == .jsDocParameterTag || lastLocation.kind == .jsDocReturnTag || lastLocation.kind == .typeParameter)
                        }
                        if (meaning & result.flags).has(.variable | .function) {
                            // Expressions inside parameters use the outer scope for declarations in the function body.
                            if useOuterVariableScopeInParameter(result, location, lastLocation) {
                                useResult = false
                            } else if result.flags.has(.functionScopedVariable) {
                                // parameters are visible only inside function body, parameter list and return type
                                // technically for parameter list case here we might mix parameters and variables declared in function,
                                // however it is detected separately when checking initializers of parameters
                                // to make sure that they reference no variables declared after them.
                                useResult = lastLocation.kind == .parameter || lastLocation.flags.has(.synthesized) || lastLocation == location.type && findAncestor(result.valueDeclaration, { $0.kind == .parameter }).exists
                            }
                        }
                    } else if location.kind == .conditionalType {
                        // A type parameter declared using 'infer T' in a conditional type is visible only in
                        // the true branch of the conditional type.
                        useResult = lastLocation == location.asConditionalTypeNode.trueType
                    }
                    if useResult {
                        break loop
                    }
                    result = .none
                }
            }
            withinDeferredContext = withinDeferredContext || getIsDeferredContext(location, lastLocation)
            switch location.kind {
            case .sourceFile:
                if !isExternalOrCommonJSModule(location.asSourceFile) {
                    break
                }
                fallthrough
            case .moduleDeclaration:
                if isModuleAttributes {
                    break
                }
                let moduleSymbol = getSymbolOfDeclaration(location)
                if moduleSymbol.isNone {
                    break
                }
                let moduleExports = moduleSymbol.exports
                if location.kind == .sourceFile || (location.kind == .moduleDeclaration && location.flags.has(.ambient) && !isGlobalScopeAugmentation(location)) {
                    // It's an external module. First see if the module has an export default and if the local
                    // name of that export default matches.
                    result = moduleExports[SymbolName.default]
                    if result.exists {
                        let localSymbol = getLocalSymbolForExportDefault(result)
                        if localSymbol.exists && result.flags.has(meaning) && localSymbol.name == name {
                            break loop
                        }
                        result = .none
                    }
                    // Because of module/namespace merging, a module's exports are in scope,
                    // yet we never want to treat an export specifier as putting a member in scope.
                    // Therefore, if the name we find is purely an export specifier, it is not actually considered in scope.
                    // Two things to note about this:
                    //     1. We have to check this without calling getSymbol. The problem with calling getSymbol
                    //        on an export specifier is that it might find the export specifier itself, and try to
                    //        resolve it as an alias. This will cause the checker to consider the export specifier
                    //        a circular alias reference when it might not be.
                    //     2. We check === SymbolFlags.Alias in order to check that the symbol is *purely*
                    //        an alias. If we used &, we'd be throwing out symbols that have non alias aspects,
                    //        which is not the desired behavior.
                    let moduleExport = moduleExports[name]
                    if moduleExport.exists && moduleExport.flags == .alias && (getDeclarationOfKind(moduleExport, .exportSpecifier).exists || getDeclarationOfKind(moduleExport, .namespaceExport).exists) {
                        break
                    }
                }
                if name != SymbolName.default {
                    result = lookup(moduleExports, name, meaning & .moduleMember)
                    if result.exists {
                        if location.kind == .sourceFile && location.asSourceFile.commonJSModuleIndicator.exists && !result.flags.has(.type) {
                            result = .none
                        } else {
                            break loop
                        }
                    }
                }
            case .enumDeclaration:
                let enumSymbol = getSymbolOfDeclaration(location)
                if enumSymbol.isNone {
                    break
                }
                result = lookup(enumSymbol.exports, name, meaning & .enumMember)
                if result.exists {
                    if nameNotFoundMessage != nil && compilerOptions.getIsolatedModules() && !location.flags.has(.ambient) && location.sourceFile != result.valueDeclaration.sourceFile {
                        let isolatedModulesLikeFlagName = compilerOptions.verbatimModuleSyntax == .true ? Text("verbatimModuleSyntax") : Text("isolatedModules")
                        error(originalLocation, .cannot_access_0_from_another_file_without_qualification_when_1_is_enabled_Use_2_instead, [.string(name), .string(isolatedModulesLikeFlagName), .string(enumSymbol.name + Text(".") + name)])
                    }
                    break loop
                }
            case .propertyDeclaration:
                if !isStatic(location) {
                    let ctor = findConstructorDeclaration(location.parent)
                    if ctor.exists && ctor.locals.exists {
                        if lookup(ctor.locals, name, meaning & .value).exists {
                            // Remember the property node, it will be used later to report appropriate error
                            propertyWithInvalidInitializer = location
                        }
                    }
                }
            case .classDeclaration, .classExpression, .interfaceDeclaration:
                result = lookup(getSymbolOfDeclaration(location).members, name, meaning & .type)
                if result.exists {
                    if !isTypeParameterSymbolDeclaredInContainer(result, location) {
                        // ignore type parameters not declared in this container
                        result = .none
                        break
                    }
                    if lastLocation.exists && isStatic(lastLocation) {
                        // TypeScript 1.0 spec (April 2014): 3.4.1
                        // The scope of a type parameter extends over the entire declaration with which the type
                        // parameter list is associated, with the exception of static member declarations in classes.
                        if nameNotFoundMessage != nil {
                            error(originalLocation, .static_members_cannot_reference_class_type_parameters)
                        }
                        return .none
                    }
                    break loop
                }
                if location.kind == .classExpression && meaning.has(.class) {
                    let className = location.name
                    if className.exists && name == className.text {
                        result = location.symbol
                        break loop
                    }
                }
            case .expressionWithTypeArguments:
                if lastLocation == location.expression && location.parent.kind == .heritageClause && location.parent.asHeritageClause.token == .extendsKeyword {
                    let container = location.parent.parent
                    if container.isClassLike {
                        result = lookup(getSymbolOfDeclaration(container).members, name, meaning & .type)
                        if result.exists {
                            if nameNotFoundMessage != nil {
                                error(originalLocation, .base_class_expressions_cannot_reference_class_type_parameters)
                            }
                            return .none
                        }
                    }
                }
            // It is not legal to reference a class's own type parameters from a computed property name that
            // belongs to the class. For example:
            //
            //   function foo<T>() { return '' }
            //   class C<T> { // <-- Class's own type parameter T
            //       [foo<T>()]() { } // <-- Reference to T from class's own computed property
            //   }
            case .computedPropertyName:
                grandparent = location.parent.parent
                if grandparent.isClassLike || grandparent.kind == .interfaceDeclaration {
                    // A reference to this grandparent's type parameters would be an error
                    result = lookup(getSymbolOfDeclaration(grandparent).members, name, meaning & .type)
                    if result.exists {
                        if nameNotFoundMessage != nil {
                            error(originalLocation, .a_computed_property_name_cannot_reference_a_type_parameter_from_its_containing_type)
                        }
                        return .none
                    }
                }
            case .methodDeclaration, .constructor, .getAccessor, .setAccessor, .functionDeclaration:
                if meaning.has(.variable) && name == "arguments" {
                    result = argumentsSymbol()
                    break loop
                }
            case .functionExpression:
                if meaning.has(.variable) && name == "arguments" {
                    result = argumentsSymbol()
                    break loop
                }
                if meaning.has(.function) {
                    let functionName = location.asFunctionExpression.name
                    if functionName.exists && name == functionName.text {
                        result = location.symbol
                        break loop
                    }
                }
            case .decorator:
                // Decorators are resolved at the class declaration. Resolving at the parameter
                // or member would result in looking up locals in the method.
                //
                //   function y() {}
                //   class C {
                //       method(@y x, y) {} // <-- decorator y should be resolved at the class declaration, not the parameter.
                //   }
                //
                if location.parent.exists && location.parent.kind == .parameter {
                    location = location.parent
                }
                //   function y() {}
                //   class C {
                //       @y method(x, y) {} // <-- decorator y should be resolved at the class declaration, not the method.
                //   }
                //
                // class Decorators are resolved outside of the class to avoid referencing type parameters of that class.
                //
                //   type T = number;
                //   declare function y(x: T): any;
                //   @param(1 as T) // <-- T should resolve to the type alias outside of class C
                //   class C<T> {}
                if location.parent.exists && (isClassElement(location.parent) || location.parent.kind == .classDeclaration) {
                    location = location.parent
                }
            case .parameter:
                let parameterDeclaration = location.asParameterDeclaration
                if lastLocation.exists && (lastLocation == parameterDeclaration.initializer || lastLocation == parameterDeclaration.name && isBindingPattern(lastLocation)) {
                    if associatedDeclarationForContainingInitializerOrBindingName.isNone {
                        associatedDeclarationForContainingInitializerOrBindingName = location
                    }
                }
            case .bindingElement:
                let bindingElement = location.asBindingElement
                if lastLocation.exists && (lastLocation == bindingElement.initializer || lastLocation == bindingElement.name && isBindingPattern(lastLocation)) {
                    if isPartOfParameterDeclaration(location) && associatedDeclarationForContainingInitializerOrBindingName.isNone {
                        associatedDeclarationForContainingInitializerOrBindingName = location
                    }
                }
            case .inferType:
                if meaning.has(.typeParameter) {
                    let parameterName = location.asInferTypeNode.typeParameter.asTypeParameterDeclaration.name
                    if parameterName.exists && name == parameterName.text {
                        result = location.asInferTypeNode.typeParameter.symbol
                        break loop
                    }
                }
            case .exportSpecifier:
                let exportSpecifier = location.asExportSpecifier
                if lastLocation.exists && lastLocation == exportSpecifier.propertyName && location.parent.parent.moduleSpecifier.exists {
                    location = location.parent.parent.parent
                }
            default:
                break
            }
            if isSelfReferenceLocation(location, lastLocation) {
                lastSelfReferenceLocation = location
            }
            lastLocation = location
            // !!! In Strada, JSDocTemplateTag/JSDocParameterTag/JSDocReturnTag locations skip to
            // getEffectiveContainerForJSDocTemplateTag/getHostSignatureFromJSDoc instead of location.parent.
            // This is a no-op currently because JSDoc nodes have no locals and getEffectiveJSDocHost is not
            // fully ported for JS assignment patterns.
            location = location.parent
        }
        // We just climbed up parents looking for the name, meaning that we started in a descendant node of `lastLocation`.
        // If `result === lastSelfReferenceLocation.symbol`, that means that we are somewhere inside `lastSelfReferenceLocation` looking up a name, and resolving to `lastLocation` itself.
        // That means that this is a self-reference of `lastLocation`, and shouldn't count this when considering whether `lastLocation` is used.
        if isUse && result.exists && (lastSelfReferenceLocation.isNone || result != lastSelfReferenceLocation.symbol) {
            if symbolReferenced != nil {
                symbolReferenced(result, meaning)
            }
        }
        if result.isNone && !excludeGlobals {
            result = lookup(globals, name, meaning | .globalLookup)
        }
        if result.isNone {
            if originalLocation.exists && originalLocation.isInJavaScriptFile && originalLocation.parent.exists {
                if isRequireCall(originalLocation.parent, false) {
                    return requireSymbol
                }
            }
        }
        if nameNotFoundMessage != nil {
            if propertyWithInvalidInitializer.exists && onPropertyWithInvalidInitializer != nil && onPropertyWithInvalidInitializer(originalLocation, name, propertyWithInvalidInitializer, result) {
                return .none
            }
            if result.isNone {
                if onFailedToResolveSymbol != nil {
                    onFailedToResolveSymbol(originalLocation, name, meaning, nameNotFoundMessage)
                }
            } else {
                if onSuccessfullyResolvedSymbol != nil {
                    onSuccessfullyResolvedSymbol(originalLocation, result, meaning, lastLocation, associatedDeclarationForContainingInitializerOrBindingName, withinDeferredContext)
                }
            }
        }
        return result
    }

    func lookup(_ symbols: SymbolTable, _ name: Text, _ meaning: SymbolFlags) -> Symbol {
        if lookup != nil {
            return lookup(symbols, name, meaning)
        }
        // Default implementation does not support following aliases or merged symbols
        if !meaning.isEmpty {
            let symbol = symbols[name]
            if symbol.exists {
                if symbol.flags.has(meaning) {
                    return symbol
                }
            }
        }
        return .none
    }

    func useOuterVariableScopeInParameter(_ result: Symbol, _ location: Node, _ lastLocation: Node) -> Bool {
        if lastLocation.kind == .parameter {
            let body = location.body
            if body.exists && result.valueDeclaration.exists && result.valueDeclaration.pos >= body.pos && result.valueDeclaration.end <= body.end {
                // check for several cases where we introduce temporaries that require moving the name/initializer of the parameter to the body
                // - static field in a class expression
                // - optional chaining pre-es2020
                // - nullish coalesce pre-es2020
                // - spread assignment in binding pattern pre-es2017
                let functionLocation = location
                var declarationRequiresScopeChange = Tristate.unknown
                if getRequiresScopeChangeCache != nil {
                    declarationRequiresScopeChange = getRequiresScopeChangeCache(functionLocation)
                }
                if declarationRequiresScopeChange == .unknown {
                    declarationRequiresScopeChange = functionLocation.parameters.nodes.some(requiresScopeChange) ? .true : .false
                    if setRequiresScopeChangeCache != nil {
                        setRequiresScopeChangeCache(functionLocation, declarationRequiresScopeChange)
                    }
                }
                return declarationRequiresScopeChange != .true
            }
        }
        return false
    }

    func getSymbolOfDeclaration(_ node: Node) -> Symbol {
        if getSymbolOfDeclaration != nil {
            return getSymbolOfDeclaration(node)
        }
        // Default implementation does not support merged symbols
        return node.symbol
    }

    func argumentsSymbol() -> Symbol {
        if argumentsSymbol.isNone {
            // Default implementation synthesizes a transient symbol for `arguments`
            argumentsSymbol = newSymbol()
            argumentsSymbol.name = Text("arguments")
            argumentsSymbol.flags = .property | .transient
        }
        return argumentsSymbol
    }

    func error(_ location: Node, _ message: Message!, _ args: [LiteralValue] = []) {
        if error != nil {
            error(location, message, args)
        }
        // Default implementation does not report errors
    }

    func requiresScopeChange(_ node: Node) -> Bool {
        let d = node.asParameterDeclaration
        return requiresScopeChangeWorker(d.name) || d.initializer.exists && requiresScopeChangeWorker(d.initializer)
    }

    func requiresScopeChangeWorker(_ node: Node) -> Bool {
        switch node.kind {
        case .arrowFunction, .functionExpression, .functionDeclaration, .constructor:
            return false
        case .methodDeclaration, .getAccessor, .setAccessor, .propertyAssignment:
            return requiresScopeChangeWorker(node.name)
        case .propertyDeclaration:
            if hasStaticModifier(node) {
                return !compilerOptions.getEmitStandardClassFields()
            }
            return requiresScopeChangeWorker(node.asPropertyDeclaration.name)
        default:
            if isNullishCoalesce(node) || node.isOptionalChain {
                return compilerOptions.getEmitScriptTarget() < .es2020
            }
            if node.kind == .bindingElement && node.asBindingElement.dotDotDotToken.exists && node.parent.kind == .objectBindingPattern {
                return compilerOptions.getEmitScriptTarget() < .es2017
            }
            if isTypeNode(node) {
                return false
            }
            return node.forEachChild(requiresScopeChangeWorker)
        }
    }
}

func getLocalSymbolForExportDefault(_ symbol: Symbol) -> Symbol {
    if !isExportDefaultSymbol(symbol) || symbol.declarationList.isEmpty {
        return .none
    }
    for decl in symbol.declarationList {
        let localSymbol = decl.localSymbol
        if localSymbol.exists {
            return localSymbol
        }
    }
    return .none
}

func getIsDeferredContext(_ location: Node, _ lastLocation: Node) -> Bool {
    if location.kind != .arrowFunction && location.kind != .functionExpression {
        // initializers in instance property declaration of class like entities are executed in constructor and thus deferred
        // A name is evaluated within the enclosing scope - so it shouldn't count as deferred
        return location.kind == .typeQuery || (isFunctionLikeDeclaration(location) || location.kind == .propertyDeclaration && !isStatic(location)) && (lastLocation.isNone || lastLocation != location.name)
    }
    if lastLocation.exists && lastLocation == location.name {
        return false
    }
    // generator functions and async functions are not inlined in control flow when immediately invoked
    if location.bodyData.asteriskToken.exists || hasSyntacticModifier(location, .async) {
        return true
    }
    return getImmediatelyInvokedFunctionExpression(location).isNone
}

func isSelfReferenceLocation(_ node: Node, _ lastLocation: Node) -> Bool {
    switch node.kind {
    case .parameter:
        return lastLocation.exists && lastLocation == node.name
    case .functionDeclaration, .classDeclaration, .interfaceDeclaration, .enumDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .moduleDeclaration:
        return true
    default:
        break
    }
    return false
}

func isTypeParameterSymbolDeclaredInContainer(_ symbol: Symbol, _ container: Node) -> Bool {
    for decl in symbol.declarationList {
        if decl.kind == .typeParameter {
            let parent = decl.parent
            if parent == container {
                return true
            }
        }
    }
    return false
}

func isExportDefaultSymbol(_ symbol: Symbol) -> Bool {
    return symbol.exists && !symbol.declarationList.isEmpty && hasSyntacticModifier(symbol.declarationList[0], .default)
}
