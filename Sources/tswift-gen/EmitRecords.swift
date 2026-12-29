import Foundation


/// Accessors for the fixed-size records the checker keeps in the heap. A record is a run of 32-bit
/// slots. Each line below gives a slot and what is in it. Kinds of types share the slots of the
/// fields they have in common, so reading `target` or `mapper` never has to look at the kind.
private let records = """
Type
  0 flags TypeFlags | What the type is.
  1 objectFlags ObjectFlags
  2 idAndKind UInt32 | See `Type+Identity`.
  3 identity UInt32 | What it has in common with all instances of the type it was made from, once somebody asked.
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
  # Object types
  14 instantiations Map<TypeKey, Type>
  # References to classes, interfaces and tuples
  15 node Node | Where a deferred reference or an instantiation expression is written.
  16 typeArguments Slice<Type>
  17 lazy LazyState | How to find the members when they are asked for.
  # Classes, interfaces and tuples
  18 allTypeParameters Slice<Type> | Outer ones, own ones, then `this`.
  19 outerTypeParameterCount Int
  20 thisType Type
  21 baseTypesResolved Bool
  22 declaredMembersResolved Bool
  23 baseConstructorType Type
  24 baseTypes Slice<Type>
  25 declaredMembers SymbolTable
  26 declaredCallSignatures Slice<Signature>
  27 declaredConstructSignatures Slice<Signature>
  28 declaredIndexInfos Slice<IndexInfo>
  # Tuples
  29 elementInfos Slice<TupleElement>
  30 minLength Int
  31 fixedLength Int
  32 combinedFlags ElementFlags
  33 isReadonlyTuple Bool
  # Mapped types
  15 declaration Node
  16 typeParameter Type
  17 constraintType Type
  18 nameType Type
  19 templateType Type
  20 modifiersType Type
  21 apparentType Type
  22 containsError Bool
  # Reverse mapped types
  15 source Type
  16 mappedType Type
  # Evolving arrays
  15 elementType Type
  16 finalArrayType Type
  # Unions and intersections
  7 types Slice<Type>
  8 propertyCache SymbolTable
  14 plainPropertyCache SymbolTable | Without the members every function has.
  15 resolvedProperties Slice<Symbol>
  16 reducedType Type | Of a union.
  16 intersectionApparentType Type
  17 regularUnion Type
  17 uniqueLiteralInstantiation Type
  18 origin Type | The union, intersection or `keyof` as it was written.
  19 keyPropertyName Text
  20 constituentMap Map<Type, Type>
  21 partIdentities Slice<Int> | Of an intersection. See `Checker+RecursionIdentity`.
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
  13 composite CompositeSignature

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
  6 instantiations Map<TypeKey, Type>
  7 alias TypeAlias

MemberLayout
  0 id Int
  1 members SymbolTable
  2 baseIndices Slice<Int> | Which base type each member comes from, or -1 for its own.
  3 layoutProperties Slice<Symbol>

LazyState
  0 layout MemberLayout
  1 mapper Mapper
  2 baseTypes Slice<Type>
  3 propertiesResolved Bool

CompositeSignature
  0 isUnion Bool | Whether it stands for the signatures of a union, rather than of an intersection.
  1 signatures Slice<Signature>
"""

func emitRecords() -> Output {
    var out = Output()
    for record in records.components(separatedBy: "\n\n") { emit(record, to: &out) }
    return out
}

private func emit(_ record: String, to out: inout Output) {
    let lines = record.split(separator: "\n").map(String.init)
    out.line("struct \(lines[0]): Handle {")
    out.line("var raw: UInt32", indent: 1)
    out.line("@inline(__always) init(raw: UInt32) { self.raw = raw }", indent: 1)
    var fields: [(name: String, type: String)] = []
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
        fields.append((words[1], words[2]))
        slotCount = max(slotCount, Int(words[0])! + 1)
        if parts.count > 1 { out.line("/// " + parts[1], indent: 1) }
        out.line("@inline(__always) var \(words[1]): \(words[2]) {", indent: 1)
        out.line("get { \(words[2])(slot: Heap.load(raw, \(words[0]))) }", indent: 2)
        out.line("nonmutating set { Heap.store(raw, \(words[0]), newValue.slot) }", indent: 2)
        out.line("}", indent: 1)
    }
    out.line()
    out.line("static let slotCount = \(slotCount)", indent: 1)
    // A type takes only as many slots as its kind needs, so types have their own makers.
    if lines[0] != "Type" { emitMaker(fields, slotCount, to: &out) }
    out.line("}")
    out.line()
}

private func emitMaker(_ fields: [(name: String, type: String)], _ slotCount: Int, to out: inout Output) {
    let parameters = fields.map { "\($0.name): \($0.type) = .init(slot: 0)" }
    out.line()
    out.line("static func make(\(parameters.joined(separator: ", "))) -> Self {", indent: 1)
    out.line("let raw = CurrentArena.allocate(slots: \(slotCount))", indent: 2)
    for (index, field) in fields.enumerated() { out.line("Heap.store(raw, \(index), \(field.name).slot)", indent: 2) }
    out.line("return Self(raw: raw)", indent: 2)
    out.line("}", indent: 1)
}
