// K0c: more arguments than registers. The first 8 go in a0..a7; the
// 9th and 10th go on the stack: the caller stores them at the bottom of
// its own frame (0(sp), 4(sp)) just before the call, and the callee
// reads them from there, just above its own frame (0(s0), 4(s0)).
// expect: a0=00000226
// expect: stopped: breakpoint

int sum10(int a, int b, int c, int d, int e, int f, int g, int h, int i, int j) {
    return a + b + c + d + e + f + g + h + i + j;
}

int main(void) {
    return sum10(10, 20, 30, 40, 50, 60, 70, 80, 90, 100);   // 550 = 0x226
}
