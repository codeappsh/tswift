extension Checker {
    func getPromisedTypeOfPromise(_ t: Type) -> Type {
        return getPromisedTypeOfPromiseEx(t, .none, nil)
    }

    // Gets the "promised type" of a promise.
    // @param type The type of the promise.
    // @remarks The "promised type" of a type is the type of the "value" parameter of the "onfulfilled" callback.
    func getPromisedTypeOfPromiseEx(_ t: Type, _ errorNode: Node, _ thisTypeForErrorOut: Out<Type>!) -> Type {
        //  { // type
        //      then( // thenFunction
        //          onfulfilled: ( // onfulfilledParameterType
        //              value: T // valueParameterType
        //          ) => any
        //      ): any;
        //  }
        if isTypeAny(t) {
            return .none
        }
        let key = CachedTypeKey(kind: .promisedTypeOfPromise, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached
        }
        if isReferenceToType(t, getGlobalPromiseType()) {
            let result = getTypeArguments(t)[0]
            cachedTypes[key] = result
            return result
        }
        // primitives with a `{ then() }` won't be unwrapped/adopted.
        if allTypesAssignableToKind(getBaseConstraintOrType(t), .primitive | .never) {
            return .none
        }
        let thenFunction = getTypeOfPropertyOfType(t, SymbolName.then)
        // TODO: GH#18217
        if isTypeAny(thenFunction) {
            return .none
        }
        var thenSignatures: Slice<Signature> = .none
        if thenFunction.exists {
            thenSignatures = getSignaturesOfType(thenFunction, .call)
        }
        if thenSignatures.isEmpty {
            if errorNode.exists {
                error(errorNode, .a_promise_must_have_a_then_method)
            }
            return .none
        }
        var thisTypeForError: Type = .none
        var candidates: Slice<Signature> = .none
        for thenSignature in thenSignatures {
            let thisType = getThisTypeOfSignature(thenSignature)
            if thisType.exists && thisType != voidType && !isTypeRelatedTo(t, thisType, subtypeRelation) {
                thisTypeForError = thisType
            } else {
                candidates.append(thenSignature)
            }
        }
        if candidates.isEmpty {
            assert(thisTypeForError.exists)
            if thisTypeForErrorOut != nil {
                thisTypeForErrorOut.value = thisTypeForError
            }
            if errorNode.exists {
                error(errorNode, .the_this_context_of_type_0_is_not_assignable_to_method_s_this_of_type_1, [.string(typeToString(t)), .string(typeToString(thisTypeForError))])
            }
            return .none
        }
        let onfulfilledParameterType = getTypeWithFacts(getUnionType(candidates.mapped(getTypeOfFirstParameterOfSignature)), .neUndefinedOrNull)
        if isTypeAny(onfulfilledParameterType) {
            return .none
        }
        let onfulfilledParameterSignatures = getSignaturesOfType(onfulfilledParameterType, .call)
        if onfulfilledParameterSignatures.isEmpty {
            if errorNode.exists {
                error(errorNode, .the_first_parameter_of_the_then_method_of_a_promise_must_be_a_callback)
            }
            return .none
        }
        let result = getUnionTypeEx(onfulfilledParameterSignatures.mapped(getTypeOfFirstParameterOfSignature), .subtype, .none, .none)
        cachedTypes[key] = result
        return result
    }

    func getTypeOfFirstParameterOfSignature(_ signature: Signature) -> Type {
        return getTypeOfFirstParameterOfSignatureWithFallback(signature, neverType)
    }

    func getTypeOfFirstParameterOfSignatureWithFallback(_ signature: Signature, _ fallbackType: Type) -> Type {
        if !signature.parameters.isEmpty {
            return getTypeAtPosition(signature, 0)
        }
        return fallbackType
    }

    // Gets the "awaited type" of a type.
    // @param type The type to await.
    // @param withAlias When `true`, wraps the "awaited type" in `Awaited<T>` if needed.
    // @remarks The "awaited type" of an expression is its "promised type" if the expression is a
    // Promise-like type; otherwise, it is the type of the expression. This is used to reflect
    // The runtime behavior of the `await` keyword.
    @discardableResult
    func checkAwaitedType(_ t: Type, _ withAlias: Bool, _ errorNode: Node, _ diagnosticMessage: Message!) -> Type {
        var awaitedType: Type = .none
        if withAlias {
            awaitedType = getAwaitedTypeEx(t, errorNode, diagnosticMessage)
        } else {
            awaitedType = getAwaitedTypeNoAliasEx(t, errorNode, diagnosticMessage)
        }
        if awaitedType.exists {
            return awaitedType
        }
        return errorType
    }

    // Gets the "awaited type" of a type.
    //
    // The "awaited type" of an expression is its "promised type" if the expression is a
    // Promise-like type; otherwise, it is the type of the expression. If the "promised
    // type" is itself a Promise-like, the "promised type" is recursively unwrapped until a
    // non-promise type is found.
    //
    // This is used to reflect the runtime behavior of the `await` keyword.
    func getAwaitedType(_ t: Type) -> Type {
        return getAwaitedTypeEx(t, .none, nil)
    }

    func getAwaitedTypeEx(_ t: Type, _ errorNode: Node, _ diagnosticMessage: Message!, _ args: [LiteralValue] = []) -> Type {
        let awaitedType = getAwaitedTypeNoAliasEx(t, errorNode, diagnosticMessage, args)
        if awaitedType.exists {
            return createAwaitedTypeIfNeeded(awaitedType)
        }
        return .none
    }

    // Gets the "awaited type" of a type without introducing an `Awaited<T>` wrapper.
    func getAwaitedTypeNoAlias(_ t: Type) -> Type {
        return getAwaitedTypeNoAliasEx(t, .none, nil)
    }

    func getAwaitedTypeNoAliasEx(_ t: Type, _ errorNode: Node, _ diagnosticMessage: Message!, _ args: [LiteralValue] = []) -> Type {
        if isTypeAny(t) {
            return t
        }
        // If this is already an `Awaited<T>`, just return it. This avoids `Awaited<Awaited<T>>` in higher-order
        if isAwaitedTypeInstantiation(t) {
            return t
        }
        // If we've already cached an awaited type, return a possible `Awaited<T>` for it.
        let key = CachedTypeKey(kind: .awaitedType, typeId: t.id)
        if case let awaitedType = cachedTypes[key], awaitedType.exists {
            return awaitedType
        }
        // For a union, get a union of the awaited types of each constituent.
        if t.flags.has(.union) {
            if awaitedTypeStack.contains(t) {
                if errorNode.exists {
                    error(errorNode, .type_is_referenced_directly_or_indirectly_in_the_fulfillment_callback_of_its_own_then_method)
                }
                return .none
            }
            awaitedTypeStack.append(t)
            let mapped = mapType(t, { t in getAwaitedTypeNoAliasEx(t, errorNode, diagnosticMessage, args) })
            awaitedTypeStack.removeLast()
            cachedTypes[key] = mapped
            return mapped
        }
        // If `type` is generic and should be wrapped in `Awaited<T>`, return it.
        if isAwaitedTypeNeeded(t) {
            cachedTypes[key] = t
            return t
        }
        let thisTypeForError = Out<Type>(.none)
        let promisedType = getPromisedTypeOfPromiseEx(t, .none, thisTypeForError)
        if promisedType.exists {
            if t == promisedType || awaitedTypeStack.contains(promisedType) {
                // Verify that we don't have a bad actor in the form of a promise whose
                // promised type is the same as the promise type, or a mutually recursive
                // promise. If so, we return undefined as we cannot guess the shape. If this
                // were the actual case in the JavaScript, this Promise would never resolve.
                //
                // An example of a bad actor with a singly-recursive promise type might
                // be:
                //
                //  interface BadPromise {
                //      then(
                //          onfulfilled: (value: BadPromise) => any,
                //          onrejected: (error: any) => any): BadPromise;
                //  }
                //
                // The above interface will pass the PromiseLike check, and return a
                // promised type of `BadPromise`. Since this is a self reference, we
                // don't want to keep recursing ad infinitum.
                //
                // An example of a bad actor in the form of a mutually-recursive
                // promise type might be:
                //
                //  interface BadPromiseA {
                //      then(
                //          onfulfilled: (value: BadPromiseB) => any,
                //          onrejected: (error: any) => any): BadPromiseB;
                //  }
                //
                //  interface BadPromiseB {
                //      then(
                //          onfulfilled: (value: BadPromiseA) => any,
                //          onrejected: (error: any) => any): BadPromiseA;
                //  }
                //
                if errorNode.exists {
                    error(errorNode, .type_is_referenced_directly_or_indirectly_in_the_fulfillment_callback_of_its_own_then_method)
                }
                return .none
            }
            // Keep track of the type we're about to unwrap to avoid bad recursive promise types.
            // See the comments above for more information.
            awaitedTypeStack.append(t)
            let awaitedType = getAwaitedTypeNoAliasEx(promisedType, errorNode, diagnosticMessage, args)
            awaitedTypeStack.removeLast()
            if awaitedType.isNone {
                return .none
            }
            cachedTypes[key] = awaitedType
            return awaitedType
        }
        // The type was not a promise, so it could not be unwrapped any further.
        // As long as the type does not have a callable "then" property, it is
        // safe to return the type; otherwise, an error is reported and we return
        // undefined.
        //
        // An example of a non-promise "thenable" might be:
        //
        //  await { then(): void {} }
        //
        // The "thenable" does not match the minimal definition for a promise. When
        // a Promise/A+-compatible or ES6 promise tries to adopt this value, the promise
        // will never settle. We treat this as an error to help flag an early indicator
        // of a runtime problem. If the user wants to return this value from an async
        // function, they would need to wrap it in some other value. If they want it to
        // be treated as a promise, they can cast to <any>.
        if isThenableType(t) {
            if errorNode.exists {
                var diagnostic: Diagnostic!
                if thisTypeForError.value.exists {
                    diagnostic = newDiagnosticForNode(errorNode, .the_this_context_of_type_0_is_not_assignable_to_method_s_this_of_type_1, [.string(typeToString(t)), .string(typeToString(thisTypeForError.value))])
                }
                addDiagnostic(newDiagnosticChainForNode(diagnostic, errorNode, diagnosticMessage, args))
            }
            return .none
        }
        cachedTypes[key] = t
        return t
    }

    func isAwaitedTypeInstantiation(_ t: Type) -> Bool {
        if t.flags.has(.conditional) {
            let awaitedSymbol = getGlobalAwaitedSymbolOrNil()
            return awaitedSymbol.exists && t.alias.exists && t.alias.symbol == awaitedSymbol && t.alias.typeArguments.count == 1
        }
        return false
    }

    func isAwaitedTypeNeeded(_ t: Type) -> Bool {
        // If this is already an `Awaited<T>`, we shouldn't wrap it. This helps to avoid `Awaited<Awaited<T>>` in higher-order.
        if isTypeAny(t) || isAwaitedTypeInstantiation(t) {
            return false
        }
        // We only need `Awaited<T>` if `T` contains possibly non-primitive types.
        if isGenericObjectType(t) {
            let baseConstraint = getBaseConstraintOfType(t)
            // We only need `Awaited<T>` if `T` is a type variable that has no base constraint, or the base constraint of `T` is `any`, `unknown`, `{}`, `object`,
            // or is promise-like.
            if baseConstraint.exists {
                return baseConstraint.flags.has(.anyOrUnknown) || isEmptyObjectType(baseConstraint) || someType(baseConstraint, isThenableType)
            }
            return maybeTypeOfKind(t, .typeVariable)
        }
        return false
    }

    func createAwaitedTypeIfNeeded(_ t: Type) -> Type {
        // We wrap type `T` in `Awaited<T>` based on the following conditions:
        // - `T` is not already an `Awaited<U>`, and
        // - `T` is generic, and
        // - One of the following applies:
        //   - `T` has no base constraint, or
        //   - The base constraint of `T` is `any`, `unknown`, `object`, or `{}`, or
        //   - The base constraint of `T` is an object type with a callable `then` method.
        if isAwaitedTypeNeeded(t) {
            let awaitedType = tryCreateAwaitedType(t)
            if awaitedType.exists {
                return awaitedType
            }
        }
        return t
    }

    func tryCreateAwaitedType(_ t: Type) -> Type {
        // Nothing to do if `Awaited<T>` doesn't exist
        let awaitedSymbol = getGlobalAwaitedSymbol()
        if awaitedSymbol.exists {
            // Unwrap unions that may contain `Awaited<T>`, otherwise its possible to manufacture an `Awaited<Awaited<T> | U>` where
            // an `Awaited<T | U>` would suffice.
            return getTypeAliasInstantiation(awaitedSymbol, .of(unwrapAwaitedType(t)), .none)
        }
        return .none
    }

    // For a generic `Awaited<T>`, gets `T`.
    func unwrapAwaitedType(_ t: Type) -> Type {
        if t.flags.has(.union) {
            return mapType(t, unwrapAwaitedType)
        } else if isAwaitedTypeInstantiation(t) {
            return t.alias.typeArguments[0]
        }
        return t
    }

    func isThenableType(_ t: Type) -> Bool {
        if allTypesAssignableToKind(getBaseConstraintOrType(t), .primitive | .never) {
            // primitive types cannot be considered "thenable" since they are not objects.
            return false
        }
        let thenFunction = getTypeOfPropertyOfType(t, SymbolName.then)
        return thenFunction.exists && !getSignaturesOfType(getTypeWithFacts(thenFunction, .neUndefinedOrNull), .call).isEmpty
    }

    func getAwaitedTypeOfPromise(_ t: Type) -> Type {
        return getAwaitedTypeOfPromiseEx(t, .none, nil)
    }

    func getAwaitedTypeOfPromiseEx(_ t: Type, _ errorNode: Node, _ diagnosticMessage: Message!, _ args: [LiteralValue] = []) -> Type {
        let promisedType = getPromisedTypeOfPromiseEx(t, errorNode, nil)
        if promisedType.exists {
            return getAwaitedTypeEx(promisedType, errorNode, diagnosticMessage, args)
        }
        return .none
    }
}
