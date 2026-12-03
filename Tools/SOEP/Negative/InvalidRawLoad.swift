// Expected process failure: standard-library checked safe raw load.
let bytes:[UInt8] = [1,2,3,4]
let raw = bytes.span.bytes
print(raw.load(fromByteOffset:2,as:UInt32.self))
