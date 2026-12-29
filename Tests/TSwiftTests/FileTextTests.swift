import Darwin
import Testing
@testable import TSwift

/// A released text comes back as it was, or says that it is lost.
@Suite struct FileTextTests {
    private func withFile(_ text: String, _ body: (String) -> Void) {
        let path = "\(String(cString: getenv("TMPDIR") ?? strdup("/tmp/")))tswift-text-\(getpid())-\(UInt32.random(in: 0 ... .max)).ts"
        write(text, to: path)
        body(path)
        unlink(path)
    }

    private func write(_ text: String, to path: String) {
        let file = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        _ = Array(text.utf8).withUnsafeBytes { Darwin.write(file, $0.baseAddress, $0.count) }
        close(file)
    }

    @Test func comesBackTheSame() {
        withFile("\u{FEFF}let a = 1;\n") { path in
            var text = FileText(loaded: SourceText(path: path))
            text.release()
            let again = text.get(path)
            #expect(again.string(0, again.count) == "let a = 1;\n")
            #expect(!text.isLost)
        }
    }

    @Test func noticesThatTheFileChanged() {
        withFile("let a = 1;\n") { path in
            var text = FileText(loaded: SourceText(path: path))
            text.release()
            write("let", to: path)
            let again = text.get(path)
            #expect(again.string(0, again.count) == "let        ")
            #expect(text.isLost)
        }
    }

    @Test func keepsWhatIsNotOnDisk() {
        var text = FileText(loaded: SourceText("edited"))
        text.release()
        let same = text.get("/nowhere.ts")
        #expect(same.string(0, same.count) == "edited" && !text.isLost)
    }
}
