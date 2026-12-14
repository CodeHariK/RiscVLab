// K0c: the same fib built with -O1 (its name ends in _o1: the Makefile
// adds -O1). gcc keeps n in s0 and fib(n - 1) in s1 instead of in the
// frame, which shrinks to 16 bytes: ra, s0 and s1, saved because fib
// uses them. Compare the Disassembly and the Stack with k0c_fib's (-O0,
// every value stored to the frame and loaded back). (-O2 goes further:
// it unrolls the recursion into a few hundred instructions, correct but
// hard to follow.)
// expect: a0=00000037
// expect: stopped: breakpoint

int fib(int n) {
    if (n < 2) {
        return n;
    }
    return fib(n - 1) + fib(n - 2);
}

volatile int ten = 10;  // read at run time, so gcc can't work fib(10) out itself

int main(void) {
    return fib(ten);    // 55 = 0x37
}
