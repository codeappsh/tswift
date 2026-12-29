import Testing
@testable import TSwift

/// Finds what a dictionary with the same modules finds.
@Suite struct ModuleTableTests {
    private func key(_ name: String, _ mode: ModuleKind = .esNext) -> ProgramFile.ResolutionKey {
        ProgramFile.ResolutionKey(name: Text(name), mode: mode)
    }

    private func table(_ count: Int, folder: String = "/src") -> ModuleTable {
        var modules: [ProgramFile.ResolutionKey: ResolvedModule] = [:]
        for number in 0..<count {
            modules[key("./file\(number)", number % 2 == 0 ? .esNext : .commonJS)] = ResolvedModule(fileName: Text("\(folder)/file\(number).ts"))
        }
        return ModuleTable(modules)
    }

    @Test(arguments: [0, 1, 2, 7, 300]) func findsEveryName(count: Int) {
        _ = InternTable.shared
        let table = table(count)
        #expect(table.count == count)
        for number in 0..<count {
            let name = "./file\(number)", mode: ModuleKind = number % 2 == 0 ? .esNext : .commonJS
            #expect(table[key(name, mode)]?.fileName.string == "/src/file\(number).ts")
            #expect(table[key(name, number % 2 == 0 ? .commonJS : .esNext)] == nil)
        }
        #expect(table[key("./other")] == nil)
    }

    @Test func comparesWhereNamesLead() {
        _ = InternTable.shared
        #expect(table(20).leadsToSame(as: table(20)))
        #expect(!table(20).leadsToSame(as: table(21)))
        #expect(!table(20).leadsToSame(as: table(20, folder: "/lib")))
    }

    @Test func keepsDetails() {
        _ = InternTable.shared
        var module = ResolvedModule(fileName: Text("/a.ts"))
        #expect(module.packageName.isEmpty && module.problems.isEmpty && module.package == PackageID())
        module.packageName = Text("react")
        let copy = module
        module.linkName = Text("/link")
        #expect(module.packageName.string == "react" && module.linkName.string == "/link")
        #expect(copy.packageName.string == "react" && copy.linkName.isEmpty)
    }
}
