#include <cstdio>
__attribute__((noinline)) int combine(int a, int b) {
    int result = a + b;
    std::printf("Woody C++ fixture: %d\n", result);
    return result;
}
int main() { return combine(19, 23) == 42 ? 0 : 1; }
