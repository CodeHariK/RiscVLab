package kernel

import "base:intrinsics"
import "base:runtime"

// Formatted console output, and panics: xv6's kernel/printk.c.
//
//   printk("hart %d starting\n", cpuid())
//
// The format is xv6's: %d (signed decimal), %u (unsigned), %x (hex), %p (a
// pointer: 0x and 16 hex digits), %c, %s, %%. Odin passes the arguments as
// `any` (each with its type), so they needn't be told their size: xv6's
// %ld, %lld, %lx are taken as %d, %x.

panicking: bool // printing a panic message: printk takes no lock
panicked: bool // a panic has been printed: other harts stop printing

pr: struct {
	lock: Spinlock, // so harts' printks don't interleave
}

// The digits printint and printptr write (a variable: Odin only indexes a
// constant string with constant indices).
digits := "0123456789abcdef"

printk :: proc(format: string, args: ..any) {
	locking := !intrinsics.volatile_load(&panicking)
	if locking {
		acquire(&pr.lock)
	}
	next := 0 // the next argument
	for i := 0; i < len(format); i += 1 {
		if format[i] != '%' {
			consputc(int(format[i]))
			continue
		}
		i += 1
		for i < len(format) && format[i] == 'l' {
			i += 1 // %ld, %llx: sizes the arguments know themselves
		}
		if i >= len(format) {
			break
		}
		verb := format[i]
		switch verb {
		case 'd', 'u', 'x', 'p', 'c', 's':
			if next < len(args) {
				print_arg(args[next], verb)
				next += 1
			} else {
				consputc('%') // no argument for it: show the verb
				consputc(int(verb))
			}
		case '%':
			consputc('%')
		case:
			// An unknown % sequence: print it, to draw attention.
			consputc('%')
			consputc(int(verb))
		}
	}
	if locking {
		release(&pr.lock)
	}
}

// One argument, as `verb` says.
@(private = "file")
print_arg :: proc(arg: any, verb: u8) {
	switch verb {
	case 's':
		switch s in arg {
		case string:
			for i in 0 ..< len(s) {
				consputc(int(s[i]))
			}
		case cstring:
			if s == nil {
				print_string("(null)")
			} else {
				print_string(string(s))
			}
		case:
			print_string("%!s")
		}
	case 'c':
		value, _ := integer_value(arg)
		consputc(int(value))
	case 'p':
		value, _ := integer_value(arg)
		printptr(value)
	case:
		value, signed := integer_value(arg)
		switch verb {
		case 'd':
			printint(value, 10, signed)
		case 'u':
			printint(value, 10, false)
		case 'x':
			printint(value, 16, false)
		}
	}
}

@(private = "file")
print_string :: proc(text: string) {
	for i in 0 ..< len(text) {
		consputc(int(text[i]))
	}
}

// The argument's bits as a u64, and whether its type is signed: any
// integer, a rune, a bool, a uintptr, or a pointer.
@(private = "file")
integer_value :: proc(arg: any) -> (value: u64, signed: bool) {
	switch v in arg {
	case int:
		return u64(v), true
	case i8:
		return u64(v), true
	case i16:
		return u64(v), true
	case i32:
		return u64(v), true
	case i64:
		return u64(v), true
	case rune:
		return u64(v), true
	case uint:
		return u64(v), false
	case u8:
		return u64(v), false
	case u16:
		return u64(v), false
	case u32:
		return u64(v), false
	case u64:
		return v, false
	case uintptr:
		return u64(v), false
	case rawptr:
		return u64(uintptr(v)), false
	case bool:
		return 1 if v else 0, false
	}
	// Any other pointer (^Proc, [^]u8): its address.
	info := runtime.type_info_base(type_info_of(arg.id))
	#partial switch _ in info.variant {
	case runtime.Type_Info_Pointer, runtime.Type_Info_Multi_Pointer:
		return u64((^uintptr)(arg.data)^), false
	}
	return 0, false
}

// `x` in `base`; with `signed`, its bits are a signed number.
@(private = "file")
printint :: proc(x: u64, base: u64, signed: bool) {
	buffer: [20]u8
	magnitude := x
	negative := signed && i64(x) < 0
	if negative {
		magnitude = u64(-i64(x))
	}
	count := 0
	for {
		buffer[count] = digits[magnitude % base]
		count += 1
		magnitude /= base
		if magnitude == 0 {
			break
		}
	}
	if negative {
		buffer[count] = '-'
		count += 1
	}
	for count > 0 {
		count -= 1
		consputc(int(buffer[count]))
	}
}

@(private = "file")
printptr :: proc(x: u64) {
	consputc('0')
	consputc('x')
	for i in 0 ..< 16 {
		consputc(int(digits[(x >> u64(60 - 4 * i)) & 0xf]))
	}
}

// A panic: Odin's own panic("...") (and a failed assert) calls the
// context's assertion_failure_proc; main makes it this, so xv6's
// panic("kfree") is written the same here. Prints "panic: kfree" and stops
// this hart for good, and the others the next time they print.
kernel_panic :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	intrinsics.volatile_store(&panicking, true)
	printk("panic: ")
	printk("%s\n", message)
	intrinsics.volatile_store(&panicked, true)
	for {
	}
}

printkinit :: proc "contextless" () {
	initlock(&pr.lock, "pr")
}
