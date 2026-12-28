/// The modules that come with Node.
enum NodeCoreModules {
    private static let plain = [
        "assert", "assert/strict", "async_hooks", "buffer", "child_process", "cluster", "console", "constants",
        "crypto", "dgram", "diagnostics_channel", "dns", "dns/promises", "domain", "events", "fs", "fs/promises",
        "http", "http2", "https", "inspector", "inspector/promises", "module", "net", "os", "path", "path/posix",
        "path/win32", "perf_hooks", "process", "punycode", "querystring", "readline", "readline/promises", "repl",
        "stream", "stream/consumers", "stream/promises", "stream/web", "string_decoder", "sys", "timers",
        "timers/promises", "tls", "trace_events", "tty", "url", "util", "util/types", "v8", "vm", "wasi",
        "worker_threads", "zlib",
    ]
    /// These only go by their full name.
    private static let prefixed = [
        "node:quic", "node:sea", "node:sqlite", "node:test", "node:test/reporters",
    ]

    /// Those that can be written with and without `node:` in front, in the short form.
    static let names = Set(plain)
    static func isOnlyPrefixed(_ name: String) -> Bool { prefixed.contains(name) }

    nonisolated(unsafe) static let all = HandleSet<Text>.shared(plain + plain.map { "node:" + $0 } + prefixed)
}
