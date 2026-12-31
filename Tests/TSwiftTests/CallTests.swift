import Testing
@testable import TSwift

/// What is written behind the name of a function.
@Suite struct CallTests {
    private let list = """
        interface Array<T> {
            map<U>(callbackfn: (value: T, index: number, array: T[]) => U, thisArg?: any): U[]
            reduce(callbackfn: (previousValue: T, currentValue: T, currentIndex: number, array: T[]) => T): T
            reduce<U>(callbackfn: (previousValue: U, currentValue: T, currentIndex: number, array: T[]) => U, initialValue: U): U
            sort(compareFn?: (a: T, b: T) => number): this
            join(separator?: string): string
            pop(): T
        }
        interface Function { call(): void }
        interface Events { click: number; key: string }
        interface Target {
            on<K extends keyof Events>(type: K, listener: (this: Target, ev: Events[K]) => any, options?: boolean): void
            onload: ((ev: number) => any) | null
        }
        interface Later<T> { then<R>(done?: ((value: T) => R) | null, failed?: ((reason: any) => R) | null): Later<R> }
        declare const Later: { new <T>(executor: (resolve: (value: T) => void, reject: (reason?: any) => void) => void): Later<T> }
        declare function timer(handler: string | Function, timeout?: number, ...args: any[]): number
        declare function check(name: string, body?: () => void, timeout?: number): void
        declare function read(text: string, change?: (key: string) => any): any
        declare function state<S>(start: S | (() => S)): S
        declare function plain(a: number): void
        declare function nothing(): void
        declare function make(): () => void
        declare const target: Target
        declare const later: Later<string>
        declare class Box { constructor(size: number) }
        """

    private func call(_ text: String, in path: String = "main.ts") throws -> String? {
        try Example(["main.ts": "", "main.js": "", "list.d.ts": list], options: ["allowJs": "true"]).call(text, in: path)
    }

    @Test func functionsAsArguments() throws {
        #expect(try call("[1].map‸") == "((${1:item}) => {$2})$0")
        #expect(try call("[1].map‸", in: "main.js") == "((${1:item}) => {$2})$0")
        #expect(try call("[1].reduce‸") == "((${1:result}, ${2:item}) => {$3}, ${4:initialValue})$0")
        #expect(try call("[1].sort‸") == "((${1:a}, ${2:b}) => {$3})$0")
        #expect(try call("later.then‸") == "((${1:value}) => {$2})$0")
        #expect(try call("target.on‸") == "(\"${1:type}\", (${2:event}) => {$3})$0")
        #expect(try call("timer‸") == "(() => {$1}, ${2:timeout})$0")
        #expect(try call("check‸") == "(${1:name}, () => {$2})$0")
        #expect(try call("new Later‸") == "((${1:resolve}, ${2:reject}) => {$3})$0")
        #expect(try call("function own(size: number, done: ($a: string, last?: number) => void) {}\nown‸") == "(${1:size}, (${2:\\$a}) => {$3})$0")
    }

    @Test func otherFunctions() throws {
        #expect(try call("[1].join‸") == "($1)$0")
        #expect(try call("[1].pop‸") == "()$0")
        #expect(try call("plain‸") == "($1)$0")
        #expect(try call("nothing‸") == "()$0")
        #expect(try call("read‸") == "($1)$0")
        #expect(try call("state‸") == "($1)$0")
        #expect(try call("new Box‸") == "($1)$0")
        #expect(try call("[1].map((item) => { plain‸ })") == "($1)$0")
        #expect(try call("const a = [plain‸]") == "($1)$0")
    }

    @Test func functionsThatAreNotCalled() throws {
        #expect(try call("plain‸(1)") == nil)
        #expect(try call("plain‸.call()") == nil)
        #expect(try call("[1].map(plain‸)") == nil)
        #expect(try call("target.on('click', nothing‸)") == nil)
        #expect(try call("const f: () => void = nothing‸") == nil)
        #expect(try call("timer(nothing‸)") == nil)
        #expect(try call("target.onload‸") == nil)
        #expect(try call("type A = typeof plain‸") == nil)
        #expect(try call("export { plain‸ }") == nil)
        #expect(try call("export default plain‸") == nil)
        #expect(try call("const a = { plain‸ }") == nil)
        #expect(try call("module.exports = plain‸", in: "main.js") == nil)
        #expect(try call("const a = { onDone: plain‸ }") == nil)
        #expect(try call("const a = { done: plain‸ }") == "($1)$0")
        #expect(try call("Box‸") == nil)
        #expect(try call("const size = 1; size‸") == nil)
        #expect(try call("// plain‸") == nil)
        #expect(try call("function plain‸") == nil)
        // This one gives the function that is wanted.
        #expect(try call("target.on('click', make‸)") == "()$0")
    }

    // MARK: Statements

    private func forms(_ text: String, in path: String = "main.ts") throws -> [String] {
        try Example(["main.ts": "", "main.js": ""], options: ["allowJs": "true"]).list(text, in: path)?.items.filter { $0.snippet != nil }.map(\.label) ?? []
    }

    @Test func statements() throws {
        #expect(try forms("fo‸").contains("for of"))
        #expect(try forms("for‸").contains("for"))
        for word in ["if", "while", "do", "switch", "try", "function", "class", "interface", "enum", "async"] {
            #expect(try !forms("const a = 1\n\(word)‸").isEmpty, "\(word)")
            #expect(try !forms("function f() { \(word)‸ }").isEmpty, "\(word)")
        }
        #expect(try forms("if (a) {\n  fo‸\n}\nlet b = 1").contains("for"))
        #expect(try forms("switch (a) { case 1: fo‸ }").contains("for"))
        #expect(try !forms("fo‸", in: "main.js").contains("enum"))
        #expect(try forms("export fun‸") == ["function", "async function", "arrow function", "class", "interface", "enum"])
        #expect(try forms("export default fun‸") == ["function", "async function", "class", "interface"])
    }

    @Test func noStatements() throws {
        #expect(try forms("const a = fo‸") == [])
        #expect(try forms("plain(fo‸)") == [])
        #expect(try forms("a.fo‸") == [])
        #expect(try forms("for‸ (const a of b) {}") == [])
        #expect(try forms("class A { fo‸ }") == [])
        #expect(try forms("const a = { fo‸ }") == [])
        #expect(try forms("const a = () => fo‸") == [])
        #expect(try forms("// fo‸") == [])
        #expect(try forms("let a: fo‸") == [])
    }

    @Test func semicolons() throws {
        let example = try Example(["main.ts": ""])
        func breaks(_ text: String) throws -> Bool? { try example.list(text)?.items.first { $0.label == "switch" && $0.snippet != nil }?.snippet?.contains("break;") }
        #expect(try breaks("const a = 1;\nconst b = 2;\nsw‸") == true)
        #expect(try breaks("const a = 1\nconst b = 2\nsw‸") == false)
    }
}
