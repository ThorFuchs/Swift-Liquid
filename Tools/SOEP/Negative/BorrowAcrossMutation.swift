func conflict() -> UInt8 {
 var owner: [UInt8] = [1,2,3]
 let borrowed = owner.span
 owner.append(4)
 return borrowed[0]
}
