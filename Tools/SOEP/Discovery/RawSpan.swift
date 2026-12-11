func read(_ data: borrowing [UInt8]) -> UInt32 {
 let view = data.span.bytes
 return view.load(fromByteOffset: 0, as: UInt32.self)
}
