extension Checker {
    // Returns the effective arguments for an expression that works like a function invocation.
    func getEffectiveCallArguments(_ node: Node) -> Slice<Node> {
        if node.kind == .jsxOpeningFragment {
            // This attributes Type does not include a children property yet, the same way a fragment created with <React.Fragment> does not at this stage
            return .of(createSyntheticExpression(node, emptyFreshJsxObjectType, false, .none))
        } else if node.kind == .taggedTemplateExpression {
            let template = node.asTaggedTemplateExpression.template
            let firstArg = createSyntheticExpression(template, getGlobalTemplateStringsArrayType(), false, .none)
            if !(template.kind == .templateExpression) {
                return .of(firstArg)
            }
            let spans = template.asTemplateExpression.templateSpans.nodes
            let args = Slice<Node>(zeros: spans.count + 1)
            args[0] = firstArg
            for (i, span) in spans.enumerated() {
                args[i + 1] = span.expression
            }
            return args
        } else if node.kind == .decorator {
            return getEffectiveDecoratorArguments(node)
        } else if node.kind == .binaryExpression {
            // Handles instanceof operator
            return .of(node.asBinaryExpression.left)
        } else if isJsxOpeningLikeElement(node) {
            if !node.attributes.properties.nodes.isEmpty || (node.kind == .jsxOpeningElement && !node.parent.children.nodes.isEmpty) {
                return .of(node.attributes)
            }
            return .none
        } else {
            let args = node.arguments.nodes
            let spreadIndex = getSpreadArgumentIndex(args)
            if spreadIndex >= 0 {
                // Create synthetic arguments from spreads of tuple types.
                var effectiveArgs = args.prefix(spreadIndex).clipped()
                for i in spreadIndex..<max(spreadIndex, args.count) {
                    let arg = args[i]
                    var spreadType: Type = .none
                    // We can call checkExpressionCached because spread expressions never have a contextual type.
                    if arg.kind == .spreadElement {
                        if !flowLoopStack.isEmpty {
                            spreadType = checkExpression(arg.expression)
                        } else {
                            spreadType = checkExpressionCached(arg.expression)
                        }
                    }
                    if spreadType.exists && isTupleType(spreadType) {
                        for (i, t) in getElementTypes(spreadType).enumerated() {
                            let elementInfos = spreadType.targetTupleType.elementInfos
                            let flags = elementInfos[i].flags
                            var syntheticType = t
                            if flags.has(.rest) {
                                syntheticType = createArrayType(t)
                            }
                            let syntheticArg = createSyntheticExpression(arg, syntheticType, flags.has(.variable), elementInfos[i].labeledDeclaration)
                            effectiveArgs.append(syntheticArg)
                        }
                    } else {
                        effectiveArgs.append(arg)
                    }
                }
                return effectiveArgs
            }
            return args
        }
    }

    func getSpreadArgumentIndex(_ args: Slice<Node>) -> Int {
        return args.findIndex(isSpreadArgument)
    }

    func createSyntheticExpression(_ parent: Node, _ t: Type, _ isSpread: Bool, _ tupleNameSource: Node) -> Node {
        let result = factory.makeSyntheticExpression(type: t.raw, isSpread: isSpread, tupleNameSource: tupleNameSource)
        result.loc = parent.loc
        result.parent = parent
        return result
    }

    func getSpreadIndices(_ node: Node) -> (Int, Int) {
        let links = arrayLiteralLinks.get(node)
        if !links.indicesComputed {
            var first = -1
            var last = -1
            for (i, element) in node.elements.nodes.enumerated() {
                if element.kind == .spreadElement {
                    if first < 0 {
                        first = i
                    }
                    last = i
                }
            }
            (links.firstSpreadIndex, links.lastSpreadIndex) = (first, last)
            links.indicesComputed = true
        }
        return (links.firstSpreadIndex, links.lastSpreadIndex)
    }

    // Returns the synthetic argument list for a decorator invocation.
    func getEffectiveDecoratorArguments(_ node: Node) -> Slice<Node> {
        let expr = node.expression
        let signature = getDecoratorCallSignature(node)
        if signature.exists {
            let args = Slice<Node>(zeros: signature.parameters.count)
            for (i, param) in signature.parameters.enumerated() {
                args[i] = createSyntheticExpression(expr, getTypeOfSymbol(param), false, .none)
            }
            return args
        }
        fatalError("Decorator signature not found")
    }

    func getDecoratorCallSignature(_ decorator: Node) -> Signature {
        if legacyDecorators {
            return getLegacyDecoratorCallSignature(decorator)
        }
        return getESDecoratorCallSignature(decorator)
    }

    func getLegacyDecoratorCallSignature(_ decorator: Node) -> Signature {
        let node = decorator.parent
        let links = signatureLinks.get(node)
        if links.decoratorSignature.isNone {
            links.decoratorSignature = anySignature
            switch node.kind {
            case .classDeclaration, .classExpression:
                // For a class decorator, the `target` is the type of the class (e.g. the
                // "static" or "constructor" side of the class).
                let targetType = getTypeOfSymbol(getSymbolOfDeclaration(node))
                let targetParam = newParameter(Text("target"), targetType)
                links.decoratorSignature = newCallSignature(.none, .none, .of(targetParam), getUnionType(.of(targetType, voidType)))
            case .parameter:
                if !(node.parent.kind == .constructor) && !(node.parent.kind == .methodDeclaration || node.parent.kind == .setAccessor && node.parent.parent.isClassLike) {
                    break
                }
                if getThisParameter(node.parent) == node {
                    break
                }
                let index = node.parent.parameters.nodes.index(of: node) - (getThisParameter(node.parent).exists ? 1 : 0)
                assert(index >= 0)
                // A parameter declaration decorator will have three arguments (see `ParameterDecorator` in
                // core.d.ts).
                var targetType: Type = .none
                var keyType: Type = .none
                if node.parent.kind == .constructor {
                    targetType = getTypeOfSymbol(getSymbolOfDeclaration(node.parent.parent))
                    keyType = undefinedType
                } else {
                    targetType = getParentTypeOfClassElement(node.parent)
                    keyType = getClassElementPropertyKeyType(node.parent)
                }
                let indexType = getNumberLiteralType(Double(index))
                let targetParam = newParameter(Text("target"), targetType)
                let keyParam = newParameter(Text("propertyKey"), keyType)
                let indexParam = newParameter(Text("parameterIndex"), indexType)
                links.decoratorSignature = newCallSignature(.none, .none, .of(targetParam, keyParam, indexParam), voidType)
            case .methodDeclaration, .getAccessor, .setAccessor, .propertyDeclaration:
                if !node.parent.isClassLike {
                    break
                }
                // A method or accessor declaration decorator will have either two or three arguments (see
                // `PropertyDecorator` and `MethodDecorator` in core.d.ts).
                let targetType = getParentTypeOfClassElement(node)
                let targetParam = newParameter(Text("target"), targetType)
                let keyType = getClassElementPropertyKeyType(node)
                let keyParam = newParameter(Text("propertyKey"), keyType)
                var returnType = voidType
                if !(node.kind == .propertyDeclaration) {
                    returnType = newTypedPropertyDescriptorType(getTypeOfNode(node))
                }
                let hasPropDesc = !(node.kind == .propertyDeclaration) || hasAccessorModifier(node)
                if hasPropDesc {
                    let descriptorType = newTypedPropertyDescriptorType(getTypeOfNode(node))
                    let descriptorParam = newParameter(Text("descriptor"), descriptorType)
                    links.decoratorSignature = newCallSignature(.none, .none, .of(targetParam, keyParam, descriptorParam), getUnionType(.of(returnType, voidType)))
                } else {
                    links.decoratorSignature = newCallSignature(.none, .none, .of(targetParam, keyParam), getUnionType(.of(returnType, voidType)))
                }
            default:
                break
            }
        }
        if links.decoratorSignature == anySignature {
            return .none
        }
        return links.decoratorSignature
    }

    func getESDecoratorCallSignature(_ decorator: Node) -> Signature {
        // We are considering a future change that would allow the type of a decorator to affect the type of the
        // class and its members, such as a `@Stringify` decorator changing the type of a `number` field to `string`, or
        // a `@Callable` decorator adding a call signature to a `class`. The type arguments for the various context
        // types may eventually change to reflect such mutations.
        //
        // In some cases we describe such potential mutations as coming from a "prior decorator application". It is
        // important to note that, while decorators are *evaluated* left to right, they are *applied* right to left
        // to preserve f ৹ g -> f(g(x)) application order. In these cases, a "prior" decorator usually means the
        // next decorator following this one in document order.
        //
        // The "original type" of a class or member is the type it was declared as, or the type we infer from
        // initializers, before _any_ decorators are applied.
        //
        // The type of a class or member that is a result of a prior decorator application represents the
        // "current type", i.e., the type for the declaration at the time the decorator is _applied_.
        //
        // The type of a class or member that is the result of the application of *all* relevant decorators is the
        // "final type".
        //
        // Any decorator that allows mutation or replacement will also refer to an "input type" and an
        // "output type". The "input type" corresponds to the "current type" of the declaration, while the
        // "output type" will become either the "input type/current type" for a subsequent decorator application,
        // or the "final type" for the decorated declaration.
        //
        // It is important to understand decorator application order as it relates to how the "current", "input",
        // "output", and "final" types will be determined:
        //
        //  @E2 @E1 class SomeClass {
        //      @A2 @A1 static f() {}
        //      @B2 @B1 g() {}
        //      @C2 @C1 static x;
        //      @D2 @D1 y;
        //  }
        //
        // Per [the specification][1], decorators are applied in the following order:
        //
        // 1. For each static method (incl. get/set methods and `accessor` fields), in document order:
        //    a. Apply each decorator for that method, in reverse order (`A1`, `A2`).
        // 2. For each instance method (incl. get/set methods and `accessor` fields), in document order:
        //    a. Apply each decorator for that method, in reverse order (`B1`, `B2`).
        // 3. For each static field (excl. auto-accessors), in document order:
        //    a. Apply each decorator for that field, in reverse order (`C1`, `C2`).
        // 4. For each instance field (excl. auto-accessors), in document order:
        //    a. Apply each decorator for that field, in reverse order (`D1`, `D2`).
        // 5. Apply each decorator for the class, in reverse order (`E1`, `E2`).
        //
        // As a result, "current" types at each decorator application are as follows:
        // - For `A1`, the "current" types of the class and method are their "original" types.
        // - For `A2`, the "current type" of the method is the "output type" of `A1`, and the "current type" of the
        //   class is the type of `SomeClass` where `f` is the "output type" of `A1`. This becomes the "final type"
        //   of `f`.
        // - For `B1`, the "current type" of the method is its "original type", and the "current type" of the class
        //   is the type of `SomeClass` where `f` now has its "final type".
        // - etc.
        //
        // [1]: https://arai-a.github.io/ecma262-compare/?pr=2417&id=sec-runtime-semantics-classdefinitionevaluation
        //
        // This seems complicated at first glance, but is not unlike our existing inference for functions:
        //
        //  declare function pipe<Original, A1, A2, B1, B2, C1, C2, D1, D2, E1, E2>(
        //      original: Original,
        //      a1: (input: Original, context: Context<E2>) => A1,
        //      a2: (input: A1, context: Context<E2>) => A2,
        //      b1: (input: A2, context: Context<E2>) => B1,
        //      b2: (input: B1, context: Context<E2>) => B2,
        //      c1: (input: B2, context: Context<E2>) => C1,
        //      c2: (input: C1, context: Context<E2>) => C2,
        //      d1: (input: C2, context: Context<E2>) => D1,
        //      d2: (input: D1, context: Context<E2>) => D2,
        //      e1: (input: D2, context: Context<E2>) => E1,
        //      e2: (input: E1, context: Context<E2>) => E2,
        //  ): E2;
        // When a decorator is applied, it is passed two arguments: "target", which is a value representing the
        // thing being decorated (constructors for classes, functions for methods/accessors, `undefined` for fields,
        // and a `{ get, set }` object for auto-accessors), and "context", which is an object that provides
        // reflection information about the decorated element, as well as the ability to add additional "extra"
        // initializers. In most cases, the "target" argument corresponds to the "input type" in some way, and the
        // return value similarly corresponds to the "output type" (though if the "output type" is `void` or
        // `undefined` then the "output type" is the "input type").
        let node = decorator.parent
        let links = signatureLinks.get(node)
        if links.decoratorSignature.isNone {
            links.decoratorSignature = anySignature
            switch node.kind {
            case .classDeclaration, .classExpression:
                // Class decorators have a `context` of `ClassDecoratorContext<Class>`, where the `Class` type
                // argument will be the "final type" of the class after all decorators are applied.
                let targetType = getTypeOfSymbol(getSymbolOfDeclaration(node))
                let contextType = newClassDecoratorContextType(targetType)
                links.decoratorSignature = newESDecoratorCallSignature(targetType, contextType, targetType)
            case .methodDeclaration, .getAccessor, .setAccessor:
                if !node.parent.isClassLike {
                    break
                }
                // Method decorators have a `context` of `ClassMethodDecoratorContext<This, Value>`, where the
                // `Value` type argument corresponds to the "final type" of the method.
                //
                // Getter decorators have a `context` of `ClassGetterDecoratorContext<This, Value>`, where the
                // `Value` type argument corresponds to the "final type" of the value returned by the getter.
                //
                // Setter decorators have a `context` of `ClassSetterDecoratorContext<This, Value>`, where the
                // `Value` type argument corresponds to the "final type" of the parameter of the setter.
                //
                // In all three cases, the `This` type argument is the "final type" of either the class or
                // instance, depending on whether the member was `static`.
                var valueType: Type = .none
                if node.kind == .methodDeclaration {
                    valueType = getOrCreateTypeFromSignature(getSignatureFromDeclaration(node))
                } else {
                    valueType = getTypeOfNode(node)
                }
                var thisType: Type = .none
                if hasStaticModifier(node) {
                    thisType = getTypeOfSymbol(getSymbolOfDeclaration(node.parent))
                } else {
                    thisType = getDeclaredTypeOfClassOrInterface(getSymbolOfDeclaration(node.parent))
                }
                // We wrap the "input type", if necessary, to match the decoration target. For getters this is
                // something like `() => inputType`, for setters it's `(value: inputType) => void` and for
                // methods it is just the input type.
                var targetType: Type = .none
                if node.kind == .getAccessor {
                    targetType = newGetterFunctionType(valueType)
                } else if node.kind == .setAccessor {
                    targetType = newSetterFunctionType(valueType)
                } else {
                    targetType = valueType
                }
                let contextType = newClassMemberDecoratorContextTypeForNode(node, thisType, valueType)
                links.decoratorSignature = newESDecoratorCallSignature(targetType, contextType, targetType)
            case .propertyDeclaration:
                if !node.parent.isClassLike {
                    break
                }
                // Field decorators have a `context` of `ClassFieldDecoratorContext<This, Value>` and
                // auto-accessor decorators have a `context` of `ClassAccessorDecoratorContext<This, Value>. In
                // both cases, the `This` type argument is the "final type" of either the class or instance,
                // depending on whether the member was `static`, and the `Value` type argument corresponds to
                // the "final type" of the value stored in the field.
                let valueType = getTypeOfNode(node)
                var thisType: Type = .none
                if hasStaticModifier(node) {
                    thisType = getTypeOfSymbol(getSymbolOfDeclaration(node.parent))
                } else {
                    thisType = getDeclaredTypeOfClassOrInterface(getSymbolOfDeclaration(node.parent))
                }
                // The `target` of an auto-accessor decorator is a `{ get, set }` object, representing the
                // runtime-generated getter and setter that are added to the class/prototype. The `target` of a
                // regular field decorator is always `undefined` as it isn't installed until it is initialized.
                var targetType: Type = .none
                if hasAccessorModifier(node) {
                    targetType = newClassAccessorDecoratorTargetType(thisType, valueType)
                } else {
                    targetType = undefinedType
                }
                // We wrap the "output type" depending on the declaration. For auto-accessors, we wrap the
                // "output type" in a `ClassAccessorDecoratorResult<This, In, Out>` type, which allows for
                // mutation of the runtime-generated getter and setter, as well as the injection of an
                // initializer mutator. For regular fields, we wrap the "output type" in an initializer mutator.
                var returnType: Type = .none
                if hasAccessorModifier(node) {
                    returnType = newClassAccessorDecoratorResultType(thisType, valueType)
                } else {
                    returnType = newClassFieldDecoratorInitializerMutatorType(thisType, valueType)
                }
                let contextType = newClassMemberDecoratorContextTypeForNode(node, thisType, valueType)
                links.decoratorSignature = newESDecoratorCallSignature(targetType, contextType, returnType)
            default:
                break
            }
        }
        if links.decoratorSignature == anySignature {
            return .none
        }
        return links.decoratorSignature
    }

    func newClassDecoratorContextType(_ classType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassDecoratorContextType(), .of(classType))
    }

    func newClassMethodDecoratorContextType(_ classType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassMethodDecoratorContextType(), .of(classType, valueType))
    }

    func newClassGetterDecoratorContextType(_ classType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassGetterDecoratorContextType(), .of(classType, valueType))
    }

    func newClassSetterDecoratorContextType(_ classType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassSetterDecoratorContextType(), .of(classType, valueType))
    }

    func newClassAccessorDecoratorContextType(_ thisType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassAccessorDecoratorContextType(), .of(thisType, valueType))
    }

    func newClassFieldDecoratorContextType(_ thisType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassFieldDecoratorContextType(), .of(thisType, valueType))
    }

    // Gets a type like `{ name: "foo", private: false, static: true }` that is used to provided member-specific
    // details that will be intersected with a decorator context type.
    func getClassMemberDecoratorContextOverrideType(_ nameType: Type, _ isPrivate: Bool, _ isStatic: Bool) -> Type {
        let kind: CachedTypeKind = isPrivate ? (isStatic ? .decoratorContextPrivateStatic : .decoratorContextPrivate) : isStatic ? .decoratorContextStatic : .decoratorContext
        let key = CachedTypeKey(kind: kind, typeId: nameType.id)
        if case let overrideType = cachedTypes[key], overrideType.exists {
            return overrideType
        }
        let members = SymbolTable.make()
        members.set(Text("name"), newProperty(Text("name"), nameType))
        members.set(Text("private"), newProperty(Text("private"), isPrivate ? trueType : falseType))
        members.set(Text("static"), newProperty(Text("static"), isStatic ? trueType : falseType))
        let overrideType = newAnonymousType(.none, members, .none, .none, .none)
        cachedTypes[key] = overrideType
        return overrideType
    }

    func newClassMemberDecoratorContextTypeForNode(_ node: Node, _ thisType: Type, _ valueType: Type) -> Type {
        let isStatic = hasStaticModifier(node)
        let isPrivate = node.name.kind == .privateIdentifier
        var nameType: Type = .none
        if isPrivate {
            nameType = getStringLiteralType(node.name.text)
        } else {
            nameType = getLiteralTypeFromPropertyName(node.name)
        }
        var contextType: Type = .none
        if node.kind == .methodDeclaration {
            contextType = newClassMethodDecoratorContextType(thisType, valueType)
        } else if node.kind == .getAccessor {
            contextType = newClassGetterDecoratorContextType(thisType, valueType)
        } else if node.kind == .setAccessor {
            contextType = newClassSetterDecoratorContextType(thisType, valueType)
        } else if isAutoAccessorPropertyDeclaration(node) {
            contextType = newClassAccessorDecoratorContextType(thisType, valueType)
        } else if node.kind == .propertyDeclaration {
            contextType = newClassFieldDecoratorContextType(thisType, valueType)
        } else {
            fatalError("Unhandled case in createClassMemberDecoratorContextTypeForNode")
        }
        let overrideType = getClassMemberDecoratorContextOverrideType(nameType, isPrivate, isStatic)
        return getIntersectionType(.of(contextType, overrideType))
    }

    func newClassAccessorDecoratorTargetType(_ thisType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassAccessorDecoratorTargetType(), .of(thisType, valueType))
    }

    func newClassAccessorDecoratorResultType(_ thisType: Type, _ valueType: Type) -> Type {
        return tryCreateTypeReference(getGlobalClassAccessorDecoratorResultType(), .of(thisType, valueType))
    }

    func newClassFieldDecoratorInitializerMutatorType(_ thisType: Type, _ valueType: Type) -> Type {
        let thisParam = newParameter(Text("this"), thisType)
        let valueParam = newParameter(SymbolName.value, valueType)
        return newFunctionType(.none, thisParam, .of(valueParam), valueType)
    }

    // Creates a call signature for an ES Decorator. This method is used by the semantics of
    // `getESDecoratorCallSignature`, which you should probably be using instead.
    func newESDecoratorCallSignature(_ targetType: Type, _ contextType: Type, _ nonOptionalReturnType: Type) -> Signature {
        let targetParam = newParameter(Text("target"), targetType)
        let contextParam = newParameter(Text("context"), contextType)
        let returnType = getUnionType(.of(nonOptionalReturnType, voidType))
        return newCallSignature(.none, .none, .of(targetParam, contextParam), returnType)
    }

    // Creates a synthetic `FunctionType`
    func newFunctionType(_ typeParameters: Slice<Type>, _ thisParameter: Symbol, _ parameters: Slice<Symbol>, _ returnType: Type) -> Type {
        let signature = newCallSignature(typeParameters, thisParameter, parameters, returnType)
        return getOrCreateTypeFromSignature(signature)
    }

    func newGetterFunctionType(_ t: Type) -> Type {
        return newFunctionType(.none, .none, .none, t)
    }

    func newSetterFunctionType(_ t: Type) -> Type {
        let valueParam = newParameter(SymbolName.value, t)
        return newFunctionType(.none, .none, .of(valueParam), voidType)
    }

    // Creates a synthetic `Signature` corresponding to a call signature.
    func newCallSignature(_ typeParameters: Slice<Type>, _ thisParameter: Symbol, _ parameters: Slice<Symbol>, _ returnType: Type) -> Signature {
        let decl = factory.makeFunctionTypeNode(typeParameters: .none, parameters: .none, type: factory.makeKeywordTypeNode(.anyKeyword))
        return newSignature(.none, decl, typeParameters, thisParameter, parameters, returnType, .none, parameters.count)
    }

    func newTypedPropertyDescriptorType(_ propertyType: Type) -> Type {
        return createTypeFromGenericGlobalType(getGlobalTypedPropertyDescriptorType(), .of(propertyType))
    }

    func getParentTypeOfClassElement(_ node: Node) -> Type {
        let classSymbol = getSymbolOfNode(node.parent)
        if isStatic(node) {
            return getTypeOfSymbol(classSymbol)
        }
        return getDeclaredTypeOfSymbol(classSymbol)
    }

    func getClassElementPropertyKeyType(_ element: Node) -> Type {
        let name = element.name
        switch name.kind {
        case .identifier, .numericLiteral, .stringLiteral:
            return getStringLiteralType(name.text)
        case .computedPropertyName:
            let nameType = checkComputedPropertyName(name)
            if isTypeAssignableToKind(nameType, .esSymbolLike) {
                return nameType
            }
            return stringType
        default:
            break
        }
        return errorType
    }
}
