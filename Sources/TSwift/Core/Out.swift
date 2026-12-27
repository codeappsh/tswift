/// A value that a function hands back through one of its parameters.
final class Out<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// Makes a value the first time it is asked for.
func memoize<Value>(_ make: @escaping () -> Value) -> () -> Value {
    var value: Value?
    return {
        if let value { return value }
        let made = make()
        value = made
        return made
    }
}

/// The number of bits needed to write `value`.
func bitCount(_ value: Int) -> Int { Int.bitWidth - value.leadingZeroBitCount }

@inline(__always) func compare<Value: Comparable>(_ a: Value, _ b: Value) -> Int { a < b ? -1 : a == b ? 0 : 1 }

/// Something went wrong, in words.
struct Failure: Error { var message: Text; init(_ message: Text) { self.message = message } }
