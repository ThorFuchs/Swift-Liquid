func f(_ value: borrowing RawSpan) -> UInt32 { value.load(fromByteOffset: 0, as: UInt32.self) }
