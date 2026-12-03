struct Token: ~Copyable { var x: Int }
func take(_ x: consuming Token) -> Int { x.x }
func invalid() -> Int {
 let item = Token(x: 1)
 let result = take(consume item)
 return result + item.x
}
