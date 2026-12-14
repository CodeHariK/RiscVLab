// K0c: an array and a struct as local variables: both live in the
// function's frame, at fixed offsets from s0. Passing the array passes
// its address (a pointer into the caller's frame); a small struct is
// passed in registers, a copy (the callee can't change the caller's).
// expect: a0=00000023
// expect: stopped: breakpoint

struct point {
    int x;
    int y;
};

void fill_squares(int *out, int count) {
    for (int i = 0; i < count; i++) {
        out[i] = i * i;     // writes into the caller's frame
    }
}

int distance(struct point p) {
    p.x = p.x < 0 ? -p.x : p.x;     // changes the copy only
    p.y = p.y < 0 ? -p.y : p.y;
    return p.x + p.y;
}

int main(void) {
    int squares[5];                 // 20 bytes of main's frame
    struct point where = {-2, 3};   // 8 more
    fill_squares(squares, 5);
    int total = 0;
    for (int i = 0; i < 5; i++) {
        total += squares[i];        // 0 + 1 + 4 + 9 + 16 = 30
    }
    return total + distance(where); // 30 + 5 = 35 = 0x23 (and where is still {-2, 3})
}
