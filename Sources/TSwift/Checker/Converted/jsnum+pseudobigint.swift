func newPseudoBigInt(_ value: Text, _ negative: Bool) -> BigIntText {
    var value = value
    value = strings_TrimLeft(value, Text("0"))
    return BigIntText(negative: negative && !value.isEmpty, base10Value: value)
}

func parsePseudoBigInt(_ stringValue: Text) -> Text {
    var stringValue = stringValue
    stringValue = stringValue.trimmingSuffix(Text("n"))
    var b1: UInt8 = 0
    if stringValue.count > 1 {
        b1 = stringValue[1]
    }
    switch b1 {
    case 0x62, 0x42, 0x6f, 0x4f, 0x78, 0x58:
        break
    // Not decimal.
    default:
        stringValue = strings_TrimLeft(stringValue, Text("0"))
        if stringValue.isEmpty {
            return Text("0")
        }
        return stringValue
    }
    let (bi, ok) = Int().setString(stringValue, 0)
    if !ok {
        fatalError("\(format(Text("Failed to parse big int: %q"), stringValue))")
    }
    return bi.string()  // !!!
}

func parseValidBigInt(_ text: Text) -> BigIntText {
    var text = text
    let (text, negative) = strings_CutPrefix(text, Text("-"))
    return newPseudoBigInt(parsePseudoBigInt(text), negative)
}

extension BigIntText {
    func compare(_ other: BigIntText) -> Int {
        if case let c = compare(sign, other.sign), c != 0 {
            return c
        }
        var c = compare(base10Value.count, other.base10Value.count)
        if c == 0 {
            c = base10Value.compare(other.base10Value)
        }
        if negative {
            c = -c
        }
        return c
    }

    var sign: Int {
        if base10Value.isEmpty {
            return 0
        }
        if negative {
            return -1
        }
        return 1
    }
}
