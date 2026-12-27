@inline(__always) func skipTrivia(_ source: SourceText, _ pos: Int) -> Int { pos < 0 ? pos : Trivia.skip(source, pos) }

extension SourceText {
    func slice(_ from: Int, _ to: Int) -> Text {
        Text(copying: UnsafeRawBufferPointer(start: UnsafeRawPointer(bitPattern: start + UInt(from)), count: to - from))
    }
    @inline(__always) subscript(_ pos: Int) -> UInt8 { byte(pos) }
}
