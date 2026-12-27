func isLineBreak(_ ch: Int) -> Bool {
    // ES5 7.3:
    // The ECMAScript line terminator characters are listed in Table 3.
    //     Table 3: Line Terminator Characters
    //     Code Unit Value     Name                    Formal Name
    //     \u000A              Line Feed               <LF>
    //     \u000D              Carriage Return         <CR>
    //     \u2028              Line separator          <LS>
    //     \u2029              Paragraph separator     <PS>
    // Only the characters in Table 3 are treated as line terminators. Other new line or line
    // breaking characters are treated as white space but not as line terminators.
    switch ch {
    case 0xa, 0xd, 0x2028, 0x2029:
        return true
    default:
        break
    }
    return false
}

// CombineSurrogatePairs canonicalizes a JS-string value produced by
// concatenation, merging any adjacent high+low surrogate sentinel pair (as
// written by EncodeJSStringRune) into the single supplementary code point they
// represent. This mirrors how concatenating two UTF-16 code units forms a
// surrogate pair in a JavaScript string. It must be applied wherever separately
// scanned string values are joined, since each half is only a lone surrogate
// until it meets its partner. Strings without a lone-surrogate sentinel (the
// common case) are returned unchanged.
func combineSurrogatePairs(_ s: Text) -> Text {
    if s.index(ofByte: surrogateUTF8Lead) < 0 {
        return s
    }
    var b: Builder = .none
    b.grow(s.count)
    var i = 0
    while i < s.count {
        let (r, size) = decodeJSStringRune(s.dropFirst(i))
        if isHighSurrogate(r) {
            if case let (low, lowSize) = decodeJSStringRune(s.dropFirst(i + size)), isLowSurrogate(low) {
                b.writeRune(surrogatePairToCodePoint(r, low))
                i += size + lowSize
                continue
            }
        }
        b.writeString(s.slice(i, i + size))
        i += size
    }
    return b.string()
}

func decodeJSStringRune(_ s: Text) -> (Int, Int) {
    if s.count >= 3 && s[0] == surrogateUTF8Lead && s[1] >= surrogateUTF8Byte1Min && s[1] <= surrogateUTF8Byte1Max && s[2] >= utf8ContMarker && s[2] <= utf8ContMax {
        return (surrogateUTF8LeadBits | Int(s[1] & utf8ContMask) << 6 | Int(s[2] & utf8ContMask), 3)
    }
    return utf8_DecodeRuneInString(s)
}

func isHighSurrogate(_ ch: Int) -> Bool {
    return utf16_IsSurrogate(ch) && ch < surrogateLowStart
}

func surrogatePairToCodePoint(_ high: Int, _ low: Int) -> Int {
    return utf16_DecodeRune(high, low)
}

func isLowSurrogate(_ ch: Int) -> Bool {
    return utf16_IsSurrogate(ch) && ch >= surrogateLowStart
}

func isWhiteSpaceLike(_ ch: Int) -> Bool {
    return isWhiteSpaceSingleLine(ch) || isLineBreak(ch)
}

func isWhiteSpaceSingleLine(_ ch: Int) -> Bool {
    // Note: nextLine is in the Zs space, and should be considered to be a whitespace.
    // It is explicitly not a line-break as it isn't in the exact set specified by EcmaScript.
    switch ch {
    case 0x20, 0x9, 0xb, 0xc, 0x0085, 0x00A0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200A, 0x200B, 0x202F, 0x205F, 0x3000, 0xFEFF:
        return true
    default:
        break
    }
    return false
}
