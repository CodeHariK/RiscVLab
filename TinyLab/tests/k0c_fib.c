// K0c: recursion. fib calls itself twice, and each call is a new frame
// on the stack with its own n (and its own saved ra and s0), so the
// stack grows as deep as the calls go (10 frames for fib(10)) and
// shrinks again as they return. The Stack tab shows them.
// expect: a0=00000037
// expect: stopped: breakpoint

int fib(int n) {
    if (n < 2) {
        return n;
    }
    return fib(n - 1) + fib(n - 2);
}

int main(void) {
    return fib(10);     // 55 = 0x37
}
