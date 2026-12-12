package tinydbg

import "core:strings"
import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Console tab: what the program printed through the UART, and the
// typed input it hasn't read yet. Click it to type: the keys then go to
// the UART (session_type) until Esc or a click somewhere else.
//
//   Console: typing goes to the UART (Esc: stop)
//   TINYLAB
//   HI_
//   waiting to be read: "!\n"
//
// The program echoes what it reads, if it wants it shown: the console
// only shows what it printed. Enter types a newline (\n), Backspace a
// DEL (0x7f), as a terminal does.

CONSOLE_LINE_HEIGHT :: 21 // the Code_Small font (16) and its spacing

// Does the Console have the keyboard?
console_focused := false

// This frame's clicks and keys for the Console. Returns true if it has the
// keyboard, so no other key (P, ...) does anything else.
console_input :: proc(session: ^Session) -> bool {
	if rl.IsMouseButtonPressed(.LEFT) {
		console_focused = clay.PointerOver(clay.ID(panel_ids[.Console]))
	}
	if !console_focused {
		return false
	}
	if rl.IsKeyPressed(.ESCAPE) {
		console_focused = false
		return true
	}
	for {
		char := rl.GetCharPressed()
		if char == 0 {
			break
		}
		if char >= ' ' && char <= '~' {
			session_type(session, u8(char))
		}
	}
	if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.KP_ENTER) {
		session_type(session, '\n')
	}
	if rl.IsKeyPressed(.BACKSPACE) || rl.IsKeyPressedRepeat(.BACKSPACE) {
		session_type(session, 0x7f)
	}
	return true
}

console_tab :: proc(session: ^Session) {
	colors := ui.palette()
	lines := 10
	if box, found := panel_box(.Console); found {
		lines = max(2, int(box.height) / CONSOLE_LINE_HEIGHT - 4)
	}
	output := last_lines(printable(session.console[:], false), lines)
	if console_focused {
		output = strings.concatenate({output, "_"}, context.temp_allocator)
	}
	wrapped_text(panel_ids[.Console], output, ui.text_config(.Code_Small, colors.text))
	if waiting := m.uart_input[m.uart_input_next:]; len(waiting) > 0 {
		text := strings.concatenate({"waiting to be read: \"", printable(waiting, true), "\""}, context.temp_allocator)
		wrapped_text(panel_ids[.Console], text, ui.text_config(.Code_Small, colors.text_dim))
	}
}

// The bytes as text the font can draw: other bytes as \n, \x7f, ... (a
// newline stays a line break unless `escape_newline`).
@(private = "file")
printable :: proc(bytes: []u8, escape_newline: bool) -> string {
	HEX := "0123456789abcdef"
	builder := strings.builder_make(context.temp_allocator)
	for c in bytes {
		switch {
		case c == '\n' && !escape_newline:
			strings.write_byte(&builder, '\n')
		case c == '\n':
			strings.write_string(&builder, "\\n")
		case c >= ' ' && c <= '~':
			strings.write_byte(&builder, c)
		case:
			strings.write_string(&builder, "\\x")
			strings.write_byte(&builder, HEX[c >> 4])
			strings.write_byte(&builder, HEX[c & 0xf])
		}
	}
	return strings.to_string(builder)
}

// The last `count` lines of `text`: the newest output stays in view.
@(private = "file")
last_lines :: proc(text: string, count: int) -> string {
	start := len(text)
	for found := 0; start > 0; start -= 1 {
		if text[start - 1] == '\n' {
			found += 1
			if found == count {
				break
			}
		}
	}
	return text[start:]
}
