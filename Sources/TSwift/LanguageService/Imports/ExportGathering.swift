import Synchronization

/// Reads the exports of many files at once, on several threads with a checker each.
enum ExportGathering {
    struct Request {
        let file: ProgramFile
        var package = ""
    }

    private final class Progress: @unchecked Sendable {
        let next = Atomic(0)
        let results: UnsafeMutableBufferPointer<[ModuleExport]>

        init(_ count: Int) {
            results = .allocate(capacity: count)
            results.initialize(repeating: [])
        }

        deinit {
            results.deinitialize()
            results.deallocate()
        }
    }

    /// What each file exports, in the same order.
    static func run(_ requests: [Request], _ program: Program, threads: Int) -> [[ModuleExport]] {
        if requests.isEmpty { return [] }
        let progress = Progress(requests.count)
        WorkerThreads.run(min(threads, requests.count)) { _ in
            let checker = Checker(program)
            checker.makesSuggestions = false
            let strings = SharedStrings()
            defer { checker.close() }
            while true {
                let index = progress.next.wrappingAdd(1, ordering: .relaxed).oldValue
                if index >= requests.count { return }
                let request = requests[index]
                progress.results[index] = checker.run {
                    ExportReader.exports(of: request.file, program, checker, package: request.package, strings: strings)
                }
            }
        }
        return Array(progress.results)
    }
}
