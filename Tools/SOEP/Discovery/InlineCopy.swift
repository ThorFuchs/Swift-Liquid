func verify() -> Bool {
 let a: InlineArray<4, UInt8> = [1,2,3,4]
 var b = a
 b[0] = 9
 return a[0] == 1 && b[0] == 9
}
