package main

import "fmt"

func add(a, b int) int {
    result := a + b // WOODY_BREAKPOINT
    return result
}

func main() {
    answer := add(19, 23)
    fmt.Printf("Woody Go fixture: %d\n", answer)
    if answer != 42 {
        panic("unexpected result")
    }
}
