#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

/* posix_spawn creates the session and opens fd 0. Darwin requires an explicit
 * TIOCSCTTY to attach that terminal. exec leaves no extra helper process. */
int main(int argc, char **argv) {
    if (argc < 2) { fputs("usage: woody-pty-host executable [args...]\n", stderr); return 64; }
    if (!isatty(STDIN_FILENO)) { fputs("Woody PTY: stdin is not a terminal\n", stderr); return 74; }
    if (ioctl(STDIN_FILENO, TIOCSCTTY, 0) == -1) { perror("Woody PTY: controlling terminal"); return 74; }
    if (tcsetpgrp(STDIN_FILENO, getpgrp()) == -1) { perror("Woody PTY: foreground process group"); return 74; }
    execvp(argv[1], argv + 1);
    int failure = errno;
    perror("Woody PTY: exec");
    return failure == ENOENT ? 127 : 126;
}
