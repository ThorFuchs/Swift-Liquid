struct Token: ~Copyable { var x: Int }
func invalid() { var items: [Token] = []; items.append(Token(x:1)) }
