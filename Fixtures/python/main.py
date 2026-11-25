import sys


def add(a, b):
    result = a + b  # WOODY_BREAKPOINT
    return result


if __name__ == "__main__":
    answer = add(19, 23)
    print("Woody Python fixture:", answer)
    print("Target interpreter:", sys.executable)
    raise SystemExit(0 if answer == 42 else 1)
