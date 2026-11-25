@inline(never)
func combine(_ a: Int, _ b: Int) -> Int {
    let result = a + b
    print("Woody Swift fixture: \(result)")
    return result
}
let result = combine(19, 23)
if result != 42 { fatalError("Wrong result") }
