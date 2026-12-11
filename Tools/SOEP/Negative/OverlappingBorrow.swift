func mutate(_ x: inout [Int], _ y: inout [Int]) { x.append(1); y.append(2) }
func invalid() {
 var values = [1,2]
 mutate(&values, &values)
}
