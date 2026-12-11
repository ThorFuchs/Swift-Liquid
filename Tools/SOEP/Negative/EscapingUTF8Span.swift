func escape() -> UTF8Span {
 let owner = String(repeating: "é", count: 40)
 return owner.utf8Span
}
