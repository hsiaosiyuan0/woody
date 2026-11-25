#include <stdio.h>

static int add(int a, int b) {
    int result = a + b;
    return result;
}

int main(void) {
    int answer = add(19, 23);
    printf("Woody native fixture: %d\n", answer);
    return answer == 42 ? 0 : 1;
}
