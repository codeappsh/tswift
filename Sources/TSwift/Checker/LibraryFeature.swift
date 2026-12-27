/// Members that types of the standard library got in later versions, to suggest a `lib` for.
struct LibraryFeature {
    let library: String
    let members: [String]

    /// The library that added a member to a type.
    static func library(of member: Text, in type: Text) -> Text {
        let member = member.string
        return byType[type.string]?.first { $0.members.contains(member) }.map { Text($0.library) } ?? .none
    }

    /// The library that a type is in.
    static func library(of type: Text) -> Text { byType[type.string].map { Text($0[0].library) } ?? .none }

    private static let byType: [String: [LibraryFeature]] = [
        "Array": [
            LibraryFeature(library: "es2015", members: [
                "find", "findIndex", "fill", "copyWithin", "entries", "keys", "values",
            ]),
            LibraryFeature(library: "es2016", members: ["includes"]),
            LibraryFeature(library: "es2019", members: ["flat", "flatMap"]),
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Iterator": [
            LibraryFeature(library: "es2015", members: []),
        ],
        "IteratorConstructor": [
            LibraryFeature(library: "es2026", members: ["concat"]),
        ],
        "RawJSON": [
            LibraryFeature(library: "es2026", members: []),
        ],
        "JSON": [
            LibraryFeature(library: "es2026", members: ["isRawJSON", "rawJSON"]),
        ],
        "AsyncIterator": [
            LibraryFeature(library: "es2015", members: []),
        ],
        "ArrayBuffer": [
            LibraryFeature(library: "es2024", members: [
                "maxByteLength", "resizable", "resize", "detached", "transfer", "transferToFixedLength",
            ]),
        ],
        "Atomics": [
            LibraryFeature(library: "es2017", members: [
                "add", "and", "compareExchange", "exchange", "isLockFree", "load", "or", "store", "sub", "wait",
                "notify", "xor",
            ]),
            LibraryFeature(library: "es2024", members: ["waitAsync"]),
        ],
        "SharedArrayBuffer": [
            LibraryFeature(library: "es2017", members: ["byteLength", "slice"]),
            LibraryFeature(library: "es2024", members: ["growable", "maxByteLength", "grow"]),
        ],
        "AsyncIterable": [
            LibraryFeature(library: "es2018", members: []),
        ],
        "AsyncIterableIterator": [
            LibraryFeature(library: "es2018", members: []),
        ],
        "AsyncGenerator": [
            LibraryFeature(library: "es2018", members: []),
        ],
        "AsyncGeneratorFunction": [
            LibraryFeature(library: "es2018", members: []),
        ],
        "RegExp": [
            LibraryFeature(library: "es2015", members: ["flags", "sticky", "unicode"]),
            LibraryFeature(library: "es2018", members: ["dotAll"]),
            LibraryFeature(library: "es2024", members: ["unicodeSets"]),
        ],
        "RegExpConstructor": [
            LibraryFeature(library: "es2025", members: ["escape"]),
        ],
        "Reflect": [
            LibraryFeature(library: "es2015", members: [
                "apply", "construct", "defineProperty", "deleteProperty", "get", "getOwnPropertyDescriptor",
                "getPrototypeOf", "has", "isExtensible", "ownKeys", "preventExtensions", "set", "setPrototypeOf",
            ]),
        ],
        "ArrayConstructor": [
            LibraryFeature(library: "es2015", members: ["from", "of"]),
            LibraryFeature(library: "es2026", members: ["fromAsync"]),
        ],
        "ObjectConstructor": [
            LibraryFeature(library: "es2015", members: [
                "assign", "getOwnPropertySymbols", "keys", "is", "setPrototypeOf",
            ]),
            LibraryFeature(library: "es2017", members: ["values", "entries", "getOwnPropertyDescriptors"]),
            LibraryFeature(library: "es2019", members: ["fromEntries"]),
            LibraryFeature(library: "es2022", members: ["hasOwn"]),
            LibraryFeature(library: "es2024", members: ["groupBy"]),
        ],
        "NumberConstructor": [
            LibraryFeature(library: "es2015", members: [
                "isFinite", "isInteger", "isNaN", "isSafeInteger", "parseFloat", "parseInt",
            ]),
        ],
        "Math": [
            LibraryFeature(library: "es2015", members: [
                "clz32", "imul", "sign", "log10", "log2", "log1p", "expm1", "cosh", "sinh", "tanh", "acosh", "asinh",
                "atanh", "hypot", "trunc", "fround", "cbrt",
            ]),
            LibraryFeature(library: "es2025", members: ["f16round"]),
            LibraryFeature(library: "es2026", members: ["sumPrecise"]),
        ],
        "Map": [
            LibraryFeature(library: "es2015", members: ["entries", "keys", "values"]),
            LibraryFeature(library: "es2026", members: ["getOrInsert", "getOrInsertComputed"]),
        ],
        "MapConstructor": [
            LibraryFeature(library: "es2024", members: ["groupBy"]),
        ],
        "Set": [
            LibraryFeature(library: "es2015", members: ["entries", "keys", "values"]),
            LibraryFeature(library: "es2025", members: [
                "union", "intersection", "difference", "symmetricDifference", "isSubsetOf", "isSupersetOf",
                "isDisjointFrom",
            ]),
        ],
        "PromiseConstructor": [
            LibraryFeature(library: "es2015", members: ["all", "race", "reject", "resolve"]),
            LibraryFeature(library: "es2020", members: ["allSettled"]),
            LibraryFeature(library: "es2021", members: ["any"]),
            LibraryFeature(library: "es2024", members: ["withResolvers"]),
            LibraryFeature(library: "es2025", members: ["try"]),
        ],
        "Symbol": [
            LibraryFeature(library: "es2015", members: ["for", "keyFor"]),
            LibraryFeature(library: "es2019", members: ["description"]),
        ],
        "WeakMap": [
            LibraryFeature(library: "es2015", members: []),
            LibraryFeature(library: "es2026", members: ["getOrInsert", "getOrInsertComputed"]),
        ],
        "WeakSet": [
            LibraryFeature(library: "es2015", members: []),
        ],
        "String": [
            LibraryFeature(library: "es2015", members: [
                "codePointAt", "includes", "endsWith", "normalize", "repeat", "startsWith", "anchor", "big", "blink",
                "bold", "fixed", "fontcolor", "fontsize", "italics", "link", "small", "strike", "sub", "sup",
            ]),
            LibraryFeature(library: "es2017", members: ["padStart", "padEnd"]),
            LibraryFeature(library: "es2019", members: ["trimStart", "trimEnd", "trimLeft", "trimRight"]),
            LibraryFeature(library: "es2020", members: ["matchAll"]),
            LibraryFeature(library: "es2021", members: ["replaceAll"]),
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2024", members: ["isWellFormed", "toWellFormed"]),
        ],
        "StringConstructor": [
            LibraryFeature(library: "es2015", members: ["fromCodePoint", "raw"]),
        ],
        "DateTimeFormat": [
            LibraryFeature(library: "es2017", members: ["formatToParts"]),
        ],
        "Promise": [
            LibraryFeature(library: "es2015", members: []),
            LibraryFeature(library: "es2018", members: ["finally"]),
        ],
        "RegExpMatchArray": [
            LibraryFeature(library: "es2018", members: ["groups"]),
        ],
        "RegExpExecArray": [
            LibraryFeature(library: "es2018", members: ["groups"]),
        ],
        "Intl": [
            LibraryFeature(library: "es2018", members: ["PluralRules"]),
            LibraryFeature(library: "es2020", members: ["RelativeTimeFormat", "Locale", "DisplayNames"]),
            LibraryFeature(library: "es2021", members: ["ListFormat", "DateTimeFormat"]),
            LibraryFeature(library: "es2022", members: ["Segmenter"]),
            LibraryFeature(library: "es2025", members: ["DurationFormat"]),
        ],
        "NumberFormat": [
            LibraryFeature(library: "es2018", members: ["formatToParts"]),
        ],
        "SymbolConstructor": [
            LibraryFeature(library: "es2020", members: ["matchAll"]),
            LibraryFeature(library: "esnext", members: ["metadata", "dispose", "asyncDispose"]),
        ],
        "DataView": [
            LibraryFeature(library: "es2020", members: ["setBigInt64", "setBigUint64", "getBigInt64", "getBigUint64"]),
            LibraryFeature(library: "es2025", members: ["setFloat16", "getFloat16"]),
        ],
        "BigInt": [
            LibraryFeature(library: "es2020", members: []),
        ],
        "RelativeTimeFormat": [
            LibraryFeature(library: "es2020", members: ["format", "formatToParts", "resolvedOptions"]),
        ],
        "Int8Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Uint8Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
            LibraryFeature(library: "es2026", members: ["toBase64", "setFromBase64", "toHex", "setFromHex"]),
        ],
        "Uint8ClampedArray": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Int16Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Uint16Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Int32Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Uint32Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Float16Array": [
            LibraryFeature(library: "es2025", members: []),
        ],
        "Float32Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Float64Array": [
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "BigInt64Array": [
            LibraryFeature(library: "es2020", members: []),
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "BigUint64Array": [
            LibraryFeature(library: "es2020", members: []),
            LibraryFeature(library: "es2022", members: ["at"]),
            LibraryFeature(library: "es2023", members: [
                "findLastIndex", "findLast", "toReversed", "toSorted", "toSpliced", "with",
            ]),
        ],
        "Error": [
            LibraryFeature(library: "es2022", members: ["cause"]),
        ],
        "ErrorConstructor": [
            LibraryFeature(library: "es2026", members: ["isError"]),
        ],
        "Uint8ArrayConstructor": [
            LibraryFeature(library: "es2026", members: ["fromBase64", "fromHex"]),
        ],
        "DisposableStack": [
            LibraryFeature(library: "esnext", members: []),
        ],
        "AsyncDisposableStack": [
            LibraryFeature(library: "esnext", members: []),
        ],
        "Date": [
            LibraryFeature(library: "esnext", members: ["toTemporalInstant"]),
        ],
    ]
}
