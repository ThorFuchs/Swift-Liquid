func invalid() -> Int {
 var first = UniqueArray<Int>()
 first.append(1)
 let second = first
 return first.count + second.count
}
