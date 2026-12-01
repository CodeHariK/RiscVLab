package view

import "core:fmt"
import "core:strings"
import clay "../../vendor/clay-odin"
import ui "../ui"
import state "../state"

// The Source tab: the source file the current instruction came from (a
// lesson's .s file; for a C program like xv6's kernel, whichever of its
// files, named above the lines), with its comments, the current line
// highlighted, long comments wrapped.

// The source file around the current instruction's line: line numbers,
// code, and comments in a dimmer colour.
@(private)
tab_source :: proc(session: ^state.Session) {
	colors := ui.palette()
	source := &session.source
	// Lines are found by physical address (where the program was
	// loaded): with paging on, through the page table.
	pc, _ := state.pc_physical(session)
	file, current, known := state.source_line_at(source, pc)
	note := state.pc_note(session)
	if !known {
		clay.TextDynamic(
			fmt.tprintf("pc 0x%x has no source line (see the Disassembly tab)", pc) if note == "" else note,
			ui.text_config(.Text, colors.text_dim),
		)
		return
	}

	lines := visible_lines(SOURCE_LINE_HEIGHT)
	if note != "" {
		clay.TextDynamic(note, ui.text_config(.Text, colors.text_dim))
		lines -= 1
	}
	if len(source.files) > 1 {
		clay.TextDynamic(state.source_file_name(source, file), ui.text_config(.Code_Small, colors.title))
		lines -= 1
	}
	file_lines := source.files[file].lines
	c_style := state.source_is_c(source, file)
	total := len(file_lines)
	first := 1 + first_visible_index(current - 1, lines, total)
	// The panel clips, and in Clay a clipping element lets its children be
	// as wide as they like, so long lines would run off the edge. Giving
	// each line the tab area's width (from last frame) makes them wrap:
	// a long comment continues below itself, lined up with its start.
	width := clay.SizingGrow()
	area_width, has_width := tab_area_width()
	if has_width {
		width = clay.SizingFixed(max(0, area_width))
	}
	// first_visible_index counts source lines, but a wrapped line takes
	// several rows: start later until the current line is back above the
	// bottom third (not while scrolled with the wheel).
	if has_width && display.code_scroll == 0 {
		keep_below := lines / 3
		for first < current && source_rows(file_lines, first, current, area_width, c_style) > lines - keep_below {
			first += 1
		}
	}
	rows := 0
	for number := first; number <= total && rows < lines; number += 1 {
		if has_width {
			rows += source_line_rows(file_lines[number - 1], area_width, c_style)
		} else {
			rows += 1
		}
		text := file_lines[number - 1]
		code, comment := split_comment(text, c_style)
		is_current := number == current
		if clay.UI(clay.ID("SourceLine", u32(number - first)))({
			layout = {sizing = {width = width}, padding = {6, 6, 2, 2}},
			backgroundColor = colors.current_line if is_current else ui.COLOR_NONE,
			cornerRadius = clay.CornerRadiusAll(3),
		}) {
			// The line number and the code keep their width; only the
			// comment (or a long line without one) wraps.
			marker := ">" if is_current else " "
			clay.TextDynamic(fmt.tprintf("%s%4d  ", marker, number), no_wrap(ui.text_config(.Code_Small, colors.text_dim)))
			if code != "" {
				config := ui.text_config(.Code_Small, colors.text)
				if comment != "" {
					config = no_wrap(config)
				}
				clay.TextDynamic(code, config)
			}
			if comment != "" {
				clay.TextDynamic(comment, ui.text_config(.Code_Small, colors.accent))
			}
		}
	}
}

// Rows the source lines `first` .. `last` take at `width` pixels.
@(private)
source_rows :: proc(lines: []string, first: int, last: int, width: f32, c_style: bool) -> int {
	rows := 0
	for number in first ..= min(last, len(lines)) {
		rows += source_line_rows(lines[number - 1], width, c_style)
	}
	return rows
}

// Rows one source line takes when the tab area is `width` pixels wide,
// laid out as tab_source does it: the line number and code don't wrap,
// and the comment (or a line without one) wraps in the space left. The
// font is monospace, so this is a count of characters; word wrapping can
// use a little more, which the bottom third leaves room for.
@(private)
source_line_rows :: proc(text: string, width: f32, c_style: bool) -> int {
	character := ui.text_width("0", .Code_Small)
	if character <= 0 {
		return 1
	}
	columns := int((width - 12) / character) // the line's padding: 6 + 6
	code, comment := split_comment(text, c_style)
	wrapping := comment if comment != "" else code
	used := 7 // "> 0012  ": marker, number, two spaces
	if comment != "" {
		used += len(code)
	}
	space := columns - used
	if space <= 0 || len(wrapping) <= space {
		return 1
	}
	return (len(wrapping) + space - 1) / space
}

// The same text style, never wrapped.
@(private)
no_wrap :: proc(config: clay.TextElementConfig) -> clay.TextElementConfig {
	result := config
	result.wrapMode = .None
	return result
}

// Splits a line at its comment: an assembly line at "#" ("addi t0, zero,
// 5   ", "# t0 = 5"), a C or Odin line at "//" (C's "#" starts #include
// and #define, Odin's #force_inline). A comment between /* and */ stays
// code-coloured.
@(private)
split_comment :: proc(line: string, c_style := false) -> (code: string, comment: string) {
	if c_style {
		if slashes := strings.index(line, "//"); slashes >= 0 {
			return line[:slashes], line[slashes:]
		}
		return line, ""
	}
	if hash := strings.index_byte(line, '#'); hash >= 0 {
		return line[:hash], line[hash:]
	}
	return line, ""
}
