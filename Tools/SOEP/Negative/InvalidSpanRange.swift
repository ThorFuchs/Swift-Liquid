// Expected process failure: standard-library checked extraction.
let bytes:[UInt8] = [1,2,3,4]
let selected = bytes.span.extracting(2..<5)
print(selected.count)
