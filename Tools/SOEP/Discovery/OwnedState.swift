// A portable, invocation-owned wrapper; this is a feasibility probe, not the parser.
struct BlockFrame { var header: Int; var body: [Int] = [] }
struct BlockState: ~Copyable {
 private var stack: [BlockFrame] = []
 mutating func push(_ value: Int) { stack.append(BlockFrame(header:value)) }
 mutating func appendToTop(_ value: Int) { stack[stack.count-1].body.append(value) }
 consuming func finish() -> Int { stack.reduce(0) { $0 + $1.header + $1.body.count } }
}
func check() -> Int { var state=BlockState();state.push(3);state.appendToTop(7);return state.finish() }
