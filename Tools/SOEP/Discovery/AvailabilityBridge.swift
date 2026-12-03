// Availability probe only: equivalent byte-count behavior on existing floors.
func byteCount(_ source: borrowing String) -> Int {
 #if os(watchOS)
 return source.utf8.count
 #else
 if #available(macOS 26, iOS 26, tvOS 26, visionOS 26, *) {
  return source.utf8Span.span.count
 }
 return source.utf8.count
 #endif
}
