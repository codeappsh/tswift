extension NodeBuilderImpl {
    func addSymbolTypeToContext(_ symbol: Symbol, _ t: Type) -> () -> Void {
        let (oldType, oldTypeExists) = ctx.enclosingSymbolTypes.lookup(symbol)
        ctx.enclosingSymbolTypes[symbol] = t
        return { () -> Void in
            if oldTypeExists {
                self.ctx.enclosingSymbolTypes[symbol] = oldType
            } else {
                self.ctx.enclosingSymbolTypes[symbol] = nil
            }
        }
    }

    func enterSignatureScope(_ signature: Signature) -> (Slice<Symbol>, () -> Void) {
        let expandedParams = ch.getExpandedParameters(signature, true)[0]
        let cleanup = enterNewScope(signature.declaration, expandedParams, signature.typeParameters, signature.parameters, signature.mapper)
        return (expandedParams, cleanup)
    }

    func enterNewScope(_ declaration: Node, _ expandedParams: Slice<Symbol>, _ typeParameters: Slice<Type>, _ originalParameters: Slice<Symbol>, _ mapper: Mapper) -> () -> Void {
        // Names given to type parameters in here can be used again outside.
        let outerScope = ctx.scope
        // For regular function/method declarations, the enclosing declaration will already be signature.declaration,
        // so this is a no-op, but for arrow functions and function expressions, the enclosing declaration will be
        // the declaration that the arrow function / function expression is assigned to.
        //
        // If the parameters or return type include "typeof globalThis.paramName", using the wrong scope will lead
        // us to believe that we can emit "typeof paramName" instead, even though that would refer to the parameter,
        // not the global. Make sure we are in the right scope by changing the enclosingDeclaration to the function.
        //
        // We can't use the declaration directly; it may be in another file and so we may lose access to symbols
        // accessible to the current enclosing declaration, or gain access to symbols not accessible to the current
        // enclosing declaration. To keep this chain accurate, insert a fake scope into the chain which makes the
        // function's parameters visible.
        var cleanupParams: (() -> Void)!
        var cleanupTypeParams: (() -> Void)!
        let oldEnclosingDecl = ctx.enclosingDeclaration
        let oldMapper = ctx.mapper
        if mapper.exists {
            ctx.mapper = mapper
        }
        if ctx.enclosingDeclaration.exists && declaration.exists {
            // As a performance optimization, reuse the same fake scope within this chain.
            // This is especially needed when we are working on an excessively deep type;
            // if we don't do this, then we spend all of our time adding more and more
            // scopes that need to be searched in isSymbolAccessible later. Since all we
            // really want to do is to mark certain names as unavailable, we can just keep
            // all of the names we're introducing in one large table and push/pop from it as
            // needed; isSymbolAccessible will walk upward and find the closest "fake" scope,
            // which will conveniently report on any and all faked scopes in the chain.
            //
            // It'd likely be better to store this somewhere else for isSymbolAccessible, but
            // since that API _only_ uses the enclosing declaration (and its parents), this is
            // seems like the best way to inject names into that search process.
            //
            // Note that we only check the most immediate enclosingDeclaration; the only place we
            // could potentially add another fake scope into the chain is right here, so we don't
            // traverse all ancestors.
            func pushFakeScope(_ kind: FakeScope, _ addAll: ((Text, Symbol) -> Void) -> Void) -> (() -> Void)? {
                // We only ever need to look two declarations upward.
                assert(ctx.enclosingDeclaration.exists)
                var existingFakeScope: Node = .none
                for scope in [ctx.enclosingDeclaration, ctx.enclosingDeclaration.parent]
                where existingFakeScope.isNone && links[scope]?.fakeScopeForSignatureDeclaration == kind {
                    existingFakeScope = scope
                }
                assert(existingFakeScope.isNone || existingFakeScope.kind == .block)
                var locals: SymbolTable = .none
                if existingFakeScope.exists {
                    locals = existingFakeScope.locals
                }
                if locals.isNone {
                    locals = SymbolTable.make()
                }
                var newLocals: [Text] = []
                var oldLocals: [(name: Text, oldSymbol: Symbol)] = []
                addAll({ (name: Text, symbol: Symbol) -> Void in
                    // Add cleanup information only if we don't own the fake scope
                    if existingFakeScope.exists {
                        let (oldSymbol, ok) = locals.lookup(name)
                        if !ok || oldSymbol.isNone {
                            newLocals.append(name)
                        } else {
                            oldLocals.append((name, oldSymbol))
                        }
                    }
                    locals.set(name, symbol)
                })
                if existingFakeScope.isNone {
                    // Use a Block for this; the type of the node doesn't matter so long as it
                    // has locals, and this is cheaper/easier than using a function-ish Node.
                    let fakeScope = f.makeBlock(statements: f.makeNodeList(Slice<Node>.empty), multiLine: false)
                    linksForScope(fakeScope).fakeScopeForSignatureDeclaration = kind
                    fakeScope.locals = locals
                    fakeScope.parent = ctx.enclosingDeclaration
                    ctx.enclosingDeclaration = fakeScope
                    return nil
                } else {
                    // We did not create the current scope, so we have to clean it up
                    func undo() {
                        for s in newLocals {
                            locals.set(s, .none)
                        }
                        for s in oldLocals {
                            locals.set(s.name, s.oldSymbol)
                        }
                    }
                    return undo
                }
            }
            if expandedParams.isNone || !expandedParams.some({ p in p.exists }) {
                cleanupParams = nil
            } else {
                cleanupParams = pushFakeScope(.params, { (add: (Text, Symbol) -> Void) -> Void in
                    if expandedParams.isNone {
                        return
                    }
                    for (pIndex, param) in expandedParams.enumerated() {
                        var originalParam: Symbol = .none
                        if pIndex < originalParameters.count {
                            originalParam = originalParameters[pIndex]
                        }
                        if originalParameters.exists && originalParam != param {
                            // Can't reference the expanded parameter name, just the original, unless we've expanded the param list for some reason
                            if originalParam.exists {
                                add(originalParam.name, originalParam)
                            }
                        } else if !param.declarationList.some({ addBoundNames(of: $0, add) }) {
                            add(param.name, param)
                        }
                    }
                })
            }
            if ctx.flags.has(.generateNamesForShadowedTypeParams) && typeParameters.exists && typeParameters.some({ p in p.exists }) {
                cleanupTypeParams = pushFakeScope(.typeParams, { (add: (Text, Symbol) -> Void) -> Void in
                    if typeParameters.isNone {
                        return
                    }
                    for typeParam in typeParameters {
                        if typeParam.isNone {
                            continue
                        }
                        let typeParamName = typeParameterToName(typeParam).text
                        add(typeParamName, typeParam.symbol)
                    }
                })
            }
        }
        return { () -> Void in
            if cleanupParams != nil {
                cleanupParams()
            }
            if cleanupTypeParams != nil {
                cleanupTypeParams()
            }
            self.ctx.scope = outerScope
            self.ctx.enclosingDeclaration = oldEnclosingDecl
            self.ctx.mapper = oldMapper
        }
    }

    /// Adds what a destructured parameter declares, false if it is not one.
    private func addBoundNames(of declaration: Node, _ add: (Text, Symbol) -> Void) -> Bool {
        guard declaration.kind == .parameter, declaration.name.exists, isBindingPattern(declaration.name) else {
            return false
        }
        addNames(in: declaration.name.asBindingPattern, add)
        return true
    }

    private func addNames(in pattern: BindingPattern, _ add: (Text, Symbol) -> Void) {
        for element in pattern.elements where element.kind == .bindingElement {
            if element.name.exists && isBindingPattern(element.name) {
                addNames(in: element.name.asBindingPattern, add)
                continue
            }
            let symbol = ch.getSymbolOfDeclaration(element)
            if symbol.exists { add(symbol.name, symbol) }
        }
    }
}
