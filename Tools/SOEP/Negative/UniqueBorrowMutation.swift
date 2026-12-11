func invalid() -> Int {
 var values = UniqueArray<Int>()
 values.append(1)
 let view = values.span
 values.append(2)
 return view[0]
}
