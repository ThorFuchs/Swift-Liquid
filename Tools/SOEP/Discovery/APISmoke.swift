import Foundation
struct FrameEvent { var kind: UInt8; var flags: UInt8; var start: Int; var end: Int; var payloadStart: Int; var payloadEnd: Int }
struct OpenBlock: ~Copyable { var kind: UInt8; var header: Int; var body: [Int] = []; consuming func finish() -> [Int] { body } }
func test() {
 let a: [UInt8] = [1,2,3,4]; let s = a.span; let part = s.extracting(1..<3); print(part[0]); let raw = s.bytes; print(raw.load(fromByteOffset:0,as:UInt32.self))
 let value = "hié"; let utf = value.utf8Span; print(utf.span.count)
 var fixed: InlineArray<4, UInt8> = [1,2,3,4]; fixed[0]=5; print(fixed[0])
 var events = UniqueArray<FrameEvent>(); events.append(FrameEvent(kind:1,flags:0,start:0,end:1,payloadStart:0,payloadEnd:1)); print(events[0].start)
 var stack = UniqueArray<OpenBlock>(); stack.append(OpenBlock(kind:1,header:2)); stack[0].body.append(3); let block = stack.removeLast(); print(block.finish())
}
test()
