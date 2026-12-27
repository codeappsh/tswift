import Darwin
import TSwift

let arguments = Array(CommandLine.arguments.dropFirst())
let usage = """
usage: tswift scan <file>                       print the tokens
       tswift tree <file>                       print the syntax tree
       tswift bindings <file>                   print the symbols and the control flow
       tswift errors <list>                    print the syntax errors of the files named in a list
       tswift bind-errors <list>                the same for errors the binder finds
       tswift cases <reference> <list>          run Microsoft's test cases, given the folder of their repository
       tswift time <threads> <rounds> <list>    time parsing the files named in a list, 0 threads for all cores
       tswift time-bind <threads> <rounds> <list>   the same, with binding
"""

func lines(of path: String) -> [String] {
    guard let file = fopen(path, "r") else { return [] }
    defer { fclose(file) }
    var result: [String] = []
    while let line = readLine(from: file) { result.append(line) }
    return result
}

func readLine(from file: UnsafeMutablePointer<FILE>) -> String? {
    var buffer: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer { free(buffer) }
    let count = getline(&buffer, &capacity, file)
    guard count > 0, let buffer else { return nil }
    let line = String(cString: buffer)
    return line.hasSuffix("\n") ? String(line.dropLast()) : line
}

switch (arguments.first, arguments.count) {
case ("scan", 2): print(dumpTokens(path: arguments[1], isJSX: arguments[1].hasSuffix("x")), terminator: "")
case ("tree", 2): print(ParseTools.dumpTree(arguments[1]), terminator: "")
case ("bindings", 2): print(ParseTools.dumpBindings(arguments[1]), terminator: "")
case ("cases", 3):
    let runner = CaseRunner(reference: arguments[1])
    for path in lines(of: arguments[2]) { runner.run(path) }
case ("bind-errors", 2): print(ParseTools.dumpErrors(lines(of: arguments[1]), fromBinder: true), terminator: "")
case ("errors", 2): print(ParseTools.dumpErrors(lines(of: arguments[1])), terminator: "")
case ("time", 4), ("time-bind", 4):
    ParseTools.time(lines(of: arguments[3]), threads: Int(arguments[1]) ?? 0, rounds: Int(arguments[2]) ?? 1,
                    binds: arguments[0] == "time-bind")
default: print(usage)
}
