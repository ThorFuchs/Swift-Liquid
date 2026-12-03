func boundedCount(_ n: Int) -> Int {
 if #available(macOS 27, iOS 27, tvOS 27, watchOS 27, visionOS 27, *) {
  var values = UniqueArray<Int>(); for i in 0..<n { values.append(i) }; return values.count
 }
 var values: [Int] = []; for i in 0..<n { values.append(i) }; return values.count
}
