import Foundation
import Testing
@testable import TSwift

/// A project in a folder of its own, checked by the command-line tool with a folder of its own for caches.
///
/// It takes a process for each run, because only a program that just started can use what was saved.
final class SavedProject {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tswift-\(UUID().uuidString)")

    init() throws {
        try write("libraries/lib.es5.d.ts", """
            interface Array<T> { length: number; [n: number]: T }
            interface Boolean {} interface CallableFunction {} interface Function {} interface IArguments {}
            interface NewableFunction {} interface Number {} interface Object {} interface RegExp {} interface String {}
            """)
        try writeConfiguration()
        try writePackage("one", "1.0.0", "import { Two } from 'two'; export interface One { two: Two; size: number }\nexport * from 'three';")
        try writePackage("two", "1.0.0", "export interface Two { name: string }")
        try write("source/main.ts", "import { One } from 'one';\ndeclare const one: One;\nexport const a: string = one.size, b: number = one.two.name;")
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func write(_ path: String, _ text: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: false, encoding: .utf8)
    }

    func writePackage(_ name: String, _ version: String, _ types: String) throws {
        try write("node_modules/\(name)/package.json", #"{ "name": "\#(name)", "version": "\#(version)", "types": "index.d.ts" }"#)
        try write("node_modules/\(name)/index.d.ts", types)
    }

    func writeConfiguration(strict: Bool = true) throws {
        try write("tsconfig.json", """
            { "compilerOptions": { "strict": \(strict), "lib": ["es5"], "module": "esnext", "moduleResolution": "bundler", "noEmit": true },
              "include": ["source"] }
            """)
    }

    func remove(_ path: String) throws { try FileManager.default.removeItem(at: folder.appending(path: path)) }

    var savedFiles: [URL] {
        let caches = folder.appending(path: "home/Library/Caches/tswift")
        return (try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
    }

    struct Run {
        let errors: String
        /// How many files there were, how many were not checked again, and whether anything came from an earlier run.
        let files: Int
        let known: Int
        let usedSaved: Bool
    }

    func check(_ arguments: String...) throws -> Run {
        let caches = folder.appending(path: "home/Library/Caches")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        let (process, output, times) = (Process(), Pipe(), Pipe())
        process.executableURL = Self.tool
        process.arguments = ["check", "--wait", folder.path, folder.appending(path: "libraries").path] + arguments
        process.environment = ["HOME": folder.appending(path: "home").path]
        (process.standardOutput, process.standardError) = (output, times)
        try process.run()
        let errors = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let summary = String(decoding: times.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationReason == .exit)
        func number(before word: String) -> Int? {
            summary.split(separator: " \(word)").first.flatMap { $0.split(separator: " ").last }.flatMap { Int($0) }
        }
        let files = number(before: "files") ?? 0
        let isUnchanged = summary.contains("nothing changed")
        let known = isUnchanged ? files : summary.contains(" known") ? number(before: "known") ?? 0 : 0
        return Run(errors: errors, files: files, known: known, usedSaved: isUnchanged || summary.contains(" saved"))
    }

    /// Checks that the next run uses what was saved or not, and that it makes no difference to the errors.
    func expect(usesSaved: Bool, _ comment: Comment, at location: SourceLocation = #_sourceLocation) throws {
        let plain = try check("--no-cache")
        let (first, second) = (try check(), try check())
        #expect(!plain.usedSaved && first.usedSaved == usesSaved && second.usedSaved, comment, sourceLocation: location)
        #expect(!plain.errors.isEmpty && first.errors == plain.errors && second.errors == plain.errors, comment, sourceLocation: location)
    }

    /// The tool is built next to the tests.
    private static let tool: URL = {
        var info = Dl_info()
        dladdr(#dsohandle, &info)
        var folder = URL(filePath: String(cString: info.dli_fname))
        while folder.pathExtension != "xctest" { folder.deleteLastPathComponent() }
        return folder.deletingLastPathComponent().appending(path: "tswift")
    }()
}

@Test func savedPackagesFollowTheDisk() throws {
    let project = try SavedProject()
    try project.expect(usesSaved: false, "the first run")
    try project.expect(usesSaved: true, "nothing changed")
    try project.write("source/more.ts", "import { Two } from 'two'; export const two: Two = {};")
    try project.expect(usesSaved: true, "only files of the project changed")
    try project.write("node_modules/two/index.d.ts", "export interface Two { name: boolean }")
    try project.expect(usesSaved: false, "a package file changed")
    try project.writePackage("three", "1.0.0", "export const three: 3;")
    try project.expect(usesSaved: false, "a missing package was installed")
    try project.remove("node_modules/three")
    try project.expect(usesSaved: false, "a package was removed")
    try project.write("node_modules/two/package.json", #"{ "name": "two", "version": "2.0.0", "types": "new.d.ts" }"#)
    try project.write("node_modules/two/new.d.ts", "export interface Two { name: bigint }")
    try project.expect(usesSaved: false, "a package has another entry")
    try project.write("node_modules/one/node_modules/two/index.d.ts", "export interface Two { name: symbol }")
    try project.expect(usesSaved: false, "a package got its own copy of another")
    try project.writeConfiguration(strict: false)
    try project.expect(usesSaved: false, "the options changed")
}

@Test func damagedSavesAreIgnored() throws {
    let project = try SavedProject()
    try project.expect(usesSaved: false, "the first run")
    for file in project.savedFiles {
        let size = try #require(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(truncate(file.path, off_t(size / 2)) == 0)
    }
    try project.expect(usesSaved: false, "half of the file is gone")
    for file in project.savedFiles { try Data(repeating: 7, count: 100_000).write(to: file) }
    try project.expect(usesSaved: false, "something else is in the file")
    #expect(project.savedFiles.count == 2)
}

@Test func nothingIsSavedWhenTurnedOff() throws {
    let project = try SavedProject()
    #expect(try !project.check("--no-cache").usedSaved)
    #expect(project.savedFiles.isEmpty)
}

@Test func oldSavesMakeRoomForNewOnes() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tswift-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let day = 24.0 * 60 * 60
    for (name, days, size) in [("new", 0.0, 400), ("recent", 1, 400), ("small", 3, 100), ("large", 2, 400), ("forgotten", 31, 1)] {
        let path = folder.appending(path: name).path
        let date = Date(timeIntervalSinceNow: -days * day)
        #expect(FileManager.default.createFile(atPath: path, contents: Data(count: size), attributes: [.modificationDate: date]))
    }
    SavedPrograms(folder: folder.path, limit: 1000).removeOldest(except: folder.appending(path: "new").path)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["new", "recent", "small"])
}
