import Darwin
import TSwift

var arguments = Array(CommandLine.arguments.dropFirst())
let usesSaved = !arguments.contains("--no-cache") && getenv("TSWIFT_NO_CACHE") == nil
arguments.removeAll { $0 == "--no-cache" }
let waitsForSave = arguments.contains("--wait")
arguments.removeAll { $0 == "--wait" }
let usage = """
usage: tswift check <project> <libraries> [threads]   check a project, given the folder of the standard library
                                                 it ends with 2 if there are errors, like tsc
                                                 packages and results are kept in ~/Library/Caches/tswift to be
                                                 faster next time, unless --no-cache or TSWIFT_NO_CACHE is given
                                                 with --wait, it only ends when they are written
       tswift files <project> <libraries>       list the files of a project
       tswift complete <project> <libraries>    say what can be typed at the places in the input: a path, a tab and an
                                                offset, and then maybe a tab and text to put there first
       tswift define <project> <libraries>      say where the names at the places in the input are defined: a path, a tab and
                                                an offset
       tswift problems <project> <libraries>    list the errors as an editor gets them, file by file, with how long each took
       tswift scan <file>                       print the tokens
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
case ("check", 3), ("check", 4):
    let threads = arguments.count == 4 ? Int(arguments[3]) ?? 0 : 0
    let tool = ProjectTool(path: arguments[1], threads: threads, libraryDirectory: arguments[2], usesSaved: usesSaved)
    guard let report = tool.check() else {
        print("cannot read the configuration of \(arguments[1])")
        exit(2)
    }
    print(report.errors, terminator: "")
    fflush(stdout)
    fputs(report.times + "\n", stderr)
    report.save(waits: waitsForSave)
    if !report.errors.isEmpty { exit(2) }
case ("files", 3): ProjectTool(path: arguments[1], threads: 0, libraryDirectory: arguments[2]).files().forEach { print($0) }
case ("complete", 3):
    guard let tool = CompletionTool(path: arguments[1], libraryDirectory: arguments[2]) else {
        print("cannot read the configuration of \(arguments[1])")
        exit(2)
    }
    while let line = readLine(from: stdin) {
        print(tool.answer(line), terminator: "")
        fflush(stdout)
    }
case ("define", 3):
    guard let tool = DefinitionTool(path: arguments[1], libraryDirectory: arguments[2]) else {
        print("cannot read the configuration of \(arguments[1])")
        exit(2)
    }
    while let line = readLine(from: stdin) {
        print(tool.answer(line), terminator: "")
        fflush(stdout)
    }
case ("problems", 3):
    guard let errors = ProblemTool.errors(path: arguments[1], libraryDirectory: arguments[2]) else {
        print("cannot read the configuration of \(arguments[1])")
        exit(2)
    }
    print(errors, terminator: "")
case ("bind-errors", 2): print(ParseTools.dumpErrors(lines(of: arguments[1]), fromBinder: true), terminator: "")
case ("errors", 2): print(ParseTools.dumpErrors(lines(of: arguments[1])), terminator: "")
case ("time", 4), ("time-bind", 4):
    ParseTools.time(lines(of: arguments[3]), threads: Int(arguments[1]) ?? 0, rounds: Int(arguments[2]) ?? 1,
                    binds: arguments[0] == "time-bind")
default: print(usage)
}
