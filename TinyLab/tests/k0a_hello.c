// K0a: printing from C: a store to the UART's DATA register sends a
// byte, through a volatile pointer (the compiler must not skip or merge
// the stores). A string is bytes in .rodata, ended by a 0; a number is
// printed digit by digit, the last digit first, into a buffer on the
// stack.
// expect: hello from C
// expect: 6 * 7 = 42
// expect: stopped: breakpoint

#define UART_DATA (*(volatile unsigned int *)0xF0002000)

void print_char(char c) {
    UART_DATA = c;
}

void print(const char *s) {
    while (*s != 0) {
        print_char(*s);
        s++;
    }
}

void print_number(unsigned int n) {
    char digits[10];                // on the stack: in print_number's frame
    int count = 0;
    do {
        digits[count] = '0' + n % 10;
        count++;
        n = n / 10;
    } while (n != 0);
    while (count > 0) {
        count--;
        print_char(digits[count]);
    }
}

int main(void) {
    print("hello from C\n");
    print("6 * 7 = ");
    print_number(6 * 7);
    print("\n");
    return 0;
}
