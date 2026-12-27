/// The value of a literal, an enum member or a constant expression.
enum LiteralValue: Hashable, Sendable {
    case none
    case string(Text)
    case number(Double)
    case bigInt(BigIntText)
    case bool(Bool)

    @inline(__always) var isNone: Bool { self == .none }
    @inline(__always) var exists: Bool { self != .none }

    var text: Text { if case .string(let text) = self { text } else { .none } }
    var number: Double { if case .number(let number) = self { number } else { 0 } }
    var bigInt: BigIntText { if case .bigInt(let value) = self { value } else { BigIntText() } }
    var bool: Bool { if case .bool(let value) = self { value } else { false } }

    var textIfAny: (Text, Bool) { if case .string(let text) = self { (text, true) } else { (.none, false) } }
    var numberIfAny: (Double, Bool) { if case .number(let number) = self { (number, true) } else { (0, false) } }
    var bigIntIfAny: (BigIntText, Bool) { if case .bigInt(let value) = self { (value, true) } else { (BigIntText(), false) } }
    var boolIfAny: (Bool, Bool) { if case .bool(let value) = self { (value, true) } else { (false, false) } }

    // MARK: In the heap, a value takes three slots: what it is, then two that depend on that.

    init(kind: UInt32, first: UInt32, second: UInt32) {
        self = switch kind {
        case 1: .string(Text(raw: first))
        case 2: .number(Double(bitPattern: UInt64(second) << 32 | UInt64(first)))
        case 3: .bigInt(BigIntText(isNegative: second != 0, digits: Text(raw: first)))
        case 4: .bool(first != 0)
        default: .none
        }
    }

    var slots: (kind: UInt32, first: UInt32, second: UInt32) {
        switch self {
        case .none: (0, 0, 0)
        case .string(let text): (1, text.raw, 0)
        case .number(let number): (2, UInt32(truncatingIfNeeded: number.bitPattern), UInt32(number.bitPattern >> 32))
        case .bigInt(let value): (3, value.digits.raw, value.isNegative ? 1 : 0)
        case .bool(let value): (4, value ? 1 : 0, 0)
        }
    }
}

/// A big integer, as decimal digits without leading zeros.
struct BigIntText: Hashable, Sendable, MapKey {
    var isNegative = false
    var digits = Text.none

    var keyBits: UInt64 { digits.keyBits << 1 | (isNegative ? 1 : 0) }
}

extension Double: MapKey {
    /// Zero and minus zero are one key, as in Go.
    var keyBits: UInt64 { self == 0 ? 0 : bitPattern }
}

extension Type {
    /// The value of a literal type.
    var value: LiteralValue {
        get { LiteralValue(kind: Heap.load(raw, 11), first: Heap.load(raw, 9), second: Heap.load(raw, 10)) }
        nonmutating set {
            let slots = newValue.slots
            Heap.store(raw, 9, slots.first)
            Heap.store(raw, 10, slots.second)
            Heap.store(raw, 11, slots.kind)
        }
    }
}

/// What came of working out a constant expression.
struct EvaluationResult {
    var value = LiteralValue.none
    var isSyntacticallyString = false
    var resolvedOtherFiles = false
    var hasExternalReferences = false
}

/// The value of an enum member.
struct EnumMemberLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    static let slotCount = 4

    var value: EvaluationResult {
        get {
            let flags = Heap.load(raw, 3)
            return EvaluationResult(
                value: LiteralValue(kind: Heap.load(raw, 0), first: Heap.load(raw, 1), second: Heap.load(raw, 2)),
                isSyntacticallyString: flags & 1 != 0, resolvedOtherFiles: flags & 2 != 0, hasExternalReferences: flags & 4 != 0)
        }
        nonmutating set {
            let slots = newValue.value.slots
            Heap.store(raw, 0, slots.kind)
            Heap.store(raw, 1, slots.first)
            Heap.store(raw, 2, slots.second)
            Heap.store(raw, 3, (newValue.isSyntacticallyString ? 1 : 0) | (newValue.resolvedOtherFiles ? 2 : 0)
                | (newValue.hasExternalReferences ? 4 : 0))
        }
    }
}
