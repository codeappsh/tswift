/// Which fields of a `Type` are in use. Unlike the flags, this never changes.
enum TypeKind: UInt32, SlotValue {
    case none
    case intrinsic, literal, uniqueSymbol
    case typeParameter, index, indexedAccess, templateLiteral, stringMapping, substitution, conditional
    // Everything from here on has members.
    case object, reference, interface, tuple, instantiationExpression, mapped, reverseMapped, evolvingArray
    case union, intersection

    @inline(__always) init(slot: UInt32) { self = unsafeBitCast(UInt8(truncatingIfNeeded: slot), to: TypeKind.self) }
    @inline(__always) var slot: UInt32 { rawValue }

    /// How many slots a type of this kind takes.
    var slotCount: Int {
        switch self {
        case .none: 0
        case .intrinsic, .uniqueSymbol: 7
        case .literal: 12
        case .typeParameter: 14
        case .index, .templateLiteral, .stringMapping: 9
        case .indexedAccess: 11
        case .substitution: 10
        case .conditional: 18
        case .object: 16
        case .instantiationExpression: 17
        case .reverseMapped: 19
        case .evolvingArray: 18
        case .reference: 19
        case .mapped: 24
        case .interface: 30
        case .tuple: 35
        case .union, .intersection: 22
        }
    }
}
