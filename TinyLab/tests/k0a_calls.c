// K0a: C on the bare machine: function calls. main calls sum_of_squares,
// which calls square twice. Each call (jal) puts the return address in
// ra; a function that calls others saves ra (and s0, its frame pointer)
// on the stack first, in its frame, and puts them back before ret. The
// arguments go in a0, a1, ...; the result comes back in a0.
// expect: stopped: breakpoint
// expect: a0=00000019

int square(int n) {
    return n * n;
}

int sum_of_squares(int a, int b) {
    return square(a) + square(b);   // 9 + 16
}

int main(void) {
    return sum_of_squares(3, 4);    // 25 = 0x19
}
