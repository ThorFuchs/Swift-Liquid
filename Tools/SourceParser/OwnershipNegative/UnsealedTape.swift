// Unvalidated records cannot be wrapped into a sealed tape by a caller.
func forgeTape(_ source: SPSourceBuffer) {
    _ = SOFrameTape(source: source, identity: nil, events: [], parts: [])
}
