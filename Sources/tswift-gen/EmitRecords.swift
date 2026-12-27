import Foundation


/// Accessors for the fixed-size records the checker keeps in the heap. A record is a run of 32-bit
/// slots. Each line below gives a slot and what is in it. Kinds of types share the slots of the
/// fields they have in common, so reading `target` or `mapper` never has to look at the kind.
private let records = """
Type
  0 flags TypeFlags | What the type is.
  1 objectFlags ObjectFlags
  2 id Int | Counts up as types are made. Decides the order of types that are otherwise equal.
  3 kind TypeKind
  4 symbol Symbol
  5 alias TypeAlias
  6 baseConstraint Type | For all types with a constraint or members.
  7 target Type | What an instantiated type was made from, or what `keyof` applies to.
  8 mapper Mapper
  # Object types, unions and intersections
  9 members SymbolTable
  10 properties Slice<Symbol>
  11 signatures Slice<Signature> | Calls first, then constructors.
  12 callSignatureCount Int
  13 indexInfos Slice<IndexInfo>
  14 withoutAbstractSignatures Type
  # Object types
  15 instantiations TypeCache
  # References to classes, interfaces and tuples
  16 node Node | Where a deferred reference or an instantiation expression is written.
  17 typeArguments Slice<Type>
  18 layout MemberLayout
  19 layoutMapper Mapper
  20 layoutBaseTypes Slice<Type>
  21 propertiesResolved Bool
  # Classes, interfaces and tuples
  22 allTypeParameters Slice<Type> | Outer ones, own ones, then `this`.
  23 outerTypeParameterCount Int
  24 thisType Type
  25 baseTypesResolved Bool
  26 declaredMembersResolved Bool
  27 baseConstructorType Type
  28 baseTypes Slice<Type>
  29 declaredMembers SymbolTable
  30 declaredCallSignatures Slice<Signature>
  31 declaredConstructSignatures Slice<Signature>
  32 declaredIndexInfos Slice<IndexInfo>
  # Tuples
  33 elementInfos Slice<TupleElement>
  34 minLength Int
  35 fixedLength Int
  36 combinedFlags ElementFlags
  37 isReadonlyTuple Bool
  # Mapped types
  16 declaration Node
  17 typeParameter Type
  18 constraintType Type
  19 nameType Type
  20 templateType Type
  21 modifiersType Type
  22 apparentType Type
  23 containsError Bool
  # Reverse mapped types
  16 source Type
  17 mappedType Type
  # Evolving arrays
  16 elementType Type
  17 finalArrayType Type
  # Unions and intersections
  7 types Slice<Type>
  8 propertyCache SymbolTable
  15 plainPropertyCache SymbolTable | Without the members every function has.
  16 resolvedProperties Slice<Symbol>
  17 reducedType Type | Of a union.
  17 intersectionApparentType Type
  18 regularUnion Type
  18 uniqueLiteralInstantiation Type
  19 origin Type | The union, intersection or `keyof` as it was written.
  20 keyPropertyName Text
  21 constituentMap TypeCache
  # Type parameters
  9 constraint Type
  10 isThisType Bool
  11 isDistributed Bool
  12 defaultType Type
  13 distributedType Type
  # keyof
  8 indexFlags IndexFlags
  # T[K]
  7 objectType Type
  8 indexType Type
  9 accessFlags AccessFlags
  10 resolvedConstraint Type
  # Template literals
  8 texts Slice<Text> | Always one more than there are types.
  # Substitutions
  7 baseType Type
  9 substitutionConstraint Type
  # Conditional types
  9 root ConditionalRoot
  10 checkType Type
  11 extendsType Type
  12 trueType Type
  13 falseType Type
  14 inferredTrueType Type
  15 defaultConstraint Type
  16 distributiveConstraint Type
  17 combinedMapper Mapper
  # Literals and intrinsic types
  6 name Text | Of an intrinsic type or a unique symbol, or the value of a string literal.
  7 freshType Type
  8 regularType Type
  9 valueLow UInt32 | A number or a boolean. Big integers keep their digits in `name`.
  10 valueHigh UInt32

Signature
  0 flags SignatureFlags
  1 id Int
  2 minArgumentCount Int
  3 resolvedMinArgumentCount Int
  4 declaration Node
  5 parameters Slice<Symbol>
  6 returnType Type
  7 target Signature
  8 mapper Mapper
  9 typeParameters Slice<Type>
  10 thisParameter Symbol
  11 typePredicate TypePredicate
  12 isolatedType Type
  13 composites Slice<Signature> | The signatures of a union or intersection this one stands for.
  14 isUnionComposite Bool

IndexInfo
  0 keyType Type
  1 valueType Type
  2 isReadonly Bool
  3 declaration Node
  4 indexSymbol Symbol
  5 components Slice<Node>

TypePredicate
  0 kind TypePredicateKind
  1 parameterIndex Int
  2 parameterName Text
  3 type Type

TypeAlias
  0 symbol Symbol
  1 typeArguments Slice<Type>

TupleElement
  0 flags ElementFlags
  1 labeledDeclaration Node

ConditionalRoot
  0 node Node
  1 checkType Type
  2 extendsType Type
  3 isDistributive Bool
  4 inferTypeParameters Slice<Type>
  5 outerTypeParameters Slice<Type>
  6 instantiations TypeCache
  7 alias TypeAlias

MemberLayout
  0 id Int
  1 members SymbolTable
  2 baseIndices Slice<Int> | Which base type each member comes from, or -1 for its own.
  3 properties Slice<Symbol>

NodeResults mirrored
  0 type Type | The type of an expression, type node or declaration.
  1 symbol Symbol | What a name refers to.
  2 flags NodeCheckFlags
  3 signature Signature
  4 more NodeExtras

NodeExtras
  0 effectsSignature Signature | The signature of a call that may assert something or never return.
  1 decoratorSignature Signature
  2 outerTypeParameters Slice<Type>
  3 hasOuterTypeParameters Bool
  4 assertedType Type
  5 flowType Type
  6 contextFreeType Type
  7 computedName Text
  8 computedNameState Int
  9 scopeChange Int
  10 reportedInAmbientContext Bool
  11 firstSpread Int
  12 lastSpread Int
  13 spreadsKnown Bool
  14 exhaustiveState Int
  15 switchTypes Slice<Type>
  16 switchTypesKnown Bool

SymbolResults mirrored
  0 merged Symbol | The symbol that took this one in.
  1 type Type
  2 target Symbol | What an instantiated symbol was made from.
  3 mapper Mapper
  4 writeType Type
  5 nameType Type
  6 containingType Type
  7 declaredType Type
  8 aliasTarget Symbol
  9 more SymbolExtras

SymbolExtras
  0 immediateTarget Symbol
  1 typeOnlyDeclaration Node
  2 isAliasReferenced Bool
  3 resolvedExports SymbolTable
  4 resolvedMembers SymbolTable
  5 lateSymbol Symbol
  6 typeParameters Slice<Type> | Of a type alias.
  7 instantiations TypeCache
  8 variances Slice<VarianceFlags>
  9 variancesKnown Bool
  10 referenceKinds SymbolFlags
  11 keyType Type
  12 syntheticOrigin Symbol
  13 deferredParent Type
  14 constituents Slice<Type>
  15 writeConstituents Slice<Type>
  16 exportTarget Symbol
  17 originatingImport Node
  18 leftSpread Symbol
  19 rightSpread Symbol
  20 lastAssignment Int
  21 isDefinitelyAssigned Bool
  22 sourceType Type | Of a property of a reverse mapped type.
  23 mappedType Type
  24 constraintType Type
  25 exportsChecked Bool
  26 interfaceChecked Bool
  27 indexSignaturesChecked Bool
  28 typeParametersChecked Bool
  29 enumChecked Bool
"""

func emitRecords() -> Output {
    var out = Output()
    for record in records.components(separatedBy: "\n\n") { emit(record, to: &out) }
    return out
}

private func emit(_ record: String, to out: inout Output) {
    let lines = record.split(separator: "\n").map(String.init)
    // Mirrored records lie in a checker's own region, at the same offset as the node or symbol they are about.
    let isMirrored = lines[0].hasSuffix(" mirrored")
    let (load, store) = isMirrored ? ("Results.load(start", "Results.store(start") : ("Heap.load(raw", "Heap.store(raw")
    if isMirrored {
        out.line("struct \(lines[0].dropLast(" mirrored".count)) {")
        out.line("let start: UInt", indent: 1)
    } else {
        out.line("struct \(lines[0]): Handle {")
        out.line("var raw: UInt32", indent: 1)
        out.line("@inline(__always) init(raw: UInt32) { self.raw = raw }", indent: 1)
    }
    var slotCount = 0
    for line in lines.dropFirst() {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") {
            out.line()
            out.line("// MARK:" + text.dropFirst(), indent: 1)
            continue
        }
        let parts = text.components(separatedBy: " | ")
        let words = parts[0].split(separator: " ", maxSplits: 2).map(String.init)
        slotCount = max(slotCount, Int(words[0])! + 1)
        if parts.count > 1 { out.line("/// " + parts[1], indent: 1) }
        out.line("@inline(__always) var \(words[1]): \(words[2]) {", indent: 1)
        out.line("get { \(words[2])(slot: \(load), \(words[0]))) }", indent: 2)
        out.line("nonmutating set { \(store), \(words[0]), newValue.slot) }", indent: 2)
        out.line("}", indent: 1)
    }
    out.line()
    out.line("static let slotCount = \(slotCount)", indent: 1)
    out.line("}")
    out.line()
}
