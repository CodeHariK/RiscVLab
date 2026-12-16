package tinydbg

import "core:fmt"
import "core:strings"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"

// Panels and tabs, as in RiscVLab's debugger (its view/panel.odin).
// Everything the window shows is a tab (tab_*.odin); a panel is a box
// that holds a list of tabs, with the selected one's content below them.
// A panel with a single tab shows its title instead of tab buttons.
// Which tabs each panel holds is the table below; where the panels sit,
// layout.odin.

Tab :: enum {
	Source,      // the .s file around pc's line (tab_source.odin)
	Disassembly, // the instructions around pc
	Registers,   // pc, x0..x31, the trap frame
	Csrs,        // the mode and the CSRs
	Memory,      // RAM around the address in use
	Stack,       // the frames from the top of the stack down to sp
	Paging,      // satp and the next step's page walk
	Devices,     // the devices' registers
	Encoding,    // the instruction at pc, field by field
	Path,        // the emulator functions the last step went through
	Console,     // the UART's output, and typing
}

tab_titles := [Tab]string {
	.Source      = "Source",
	.Disassembly = "Disassembly",
	.Registers   = "Registers",
	.Csrs        = "CSRs",
	.Memory      = "Memory",
	.Stack       = "Stack",
	.Paging      = "Paging",
	.Devices     = "Devices",
	.Encoding    = "Encoding (the instruction at pc)",
	.Path        = "Path (the last step, in the emulator)",
	.Console     = "Console",
}

// The tab buttons' ids, checked for clicks (panel_input).
tab_ids := [Tab]string {
	.Source      = "SourceTab",
	.Disassembly = "DisassemblyTab",
	.Registers   = "RegistersTab",
	.Csrs        = "CsrsTab",
	.Memory      = "MemoryTab",
	.Stack       = "StackTab",
	.Paging      = "PagingTab",
	.Devices     = "DevicesTab",
	.Encoding    = "EncodingTab",
	.Path        = "PathTab",
	.Console     = "ConsoleTab",
}

Panel :: enum {
	Code,      // the code column: Source, Disassembly
	Registers, // the middle column
	Side,      // the right column: CSRs, Memory, Stack, Paging, Devices
	Encoding,  // the bottom row, left
	Path,      // the bottom row, middle
	Console,   // the bottom row, right
}

// The panels' element ids: a tab sizes itself by its panel (last frame's
// layout).
panel_ids := [Panel]string {
	.Code      = "CodePanel",
	.Registers = "RegistersPanel",
	.Side      = "SidePanel",
	.Encoding  = "EncodingPanel",
	.Path      = "PathPanel",
	.Console   = "ConsolePanel",
}

// Which tabs each panel holds, in order.
panel_tabs := [Panel][]Tab {
	.Code      = {.Source, .Disassembly},
	.Registers = {.Registers},
	.Side      = {.Csrs, .Memory, .Stack, .Paging, .Devices},
	.Encoding  = {.Encoding},
	.Path      = {.Path},
	.Console   = {.Console},
}

// The tab each panel shows (saved in the settings).
selected_tab := [Panel]Tab {
	.Code      = .Disassembly,
	.Registers = .Registers,
	.Side      = .Csrs,
	.Encoding  = .Encoding,
	.Path      = .Path,
	.Console   = .Console,
}

// The panel that holds `tab`.
tab_panel :: proc(tab: Tab) -> Panel {
	for tabs, panel in panel_tabs {
		for candidate in tabs {
			if candidate == tab {
				return panel
			}
		}
	}
	return .Code
}

// The tab called `name` (its title or its enum name, any case), for
// tinydbg --tab.
tab_named :: proc(name: string) -> (Tab, bool) {
	for tab in Tab {
		title := strings.split(tab_titles[tab], " ", context.temp_allocator)[0]
		if strings.equal_fold(name, title) || strings.equal_fold(name, fmt.tprintf("%v", tab)) {
			return tab, true
		}
	}
	return .Source, false
}

// A click on a tab button selects it. Returns true if one was clicked.
panel_input :: proc(session: ^Session) -> bool {
	for tabs, panel in panel_tabs {
		if len(tabs) < 2 {
			continue // no buttons
		}
		for tab in tabs {
			if clicked(tab_ids[tab]) {
				selected_tab[panel] = tab
				settings_save(session)
				return true
			}
		}
	}
	return false
}

// A panel: its tab buttons (or its title), then the selected tab.
draw_panel :: proc(session: ^Session, panel: Panel, sizing: clay.Sizing) {
	colors := ui.palette()
	style := panel_style(sizing)
	if panel == .Console && console_focused {
		style.border.color = colors.accent // it has the keyboard
	}
	if clay.UI(clay.ID(panel_ids[panel]))(style) {
		tabs := panel_tabs[panel]
		if len(tabs) == 1 {
			panel_title(tab_title(tabs[0]))
		} else {
			if clay.UI()({layout = {childGap = 6, padding = {0, 0, 0, 8}}}) {
				for tab in tabs {
					ui.tab(tab_ids[tab], tab_titles[tab], selected_tab[panel] == tab)
				}
			}
		}
		draw_tab(session, selected_tab[panel])
	}
}

// A tab's title, with what it is doing now (the Console's typing).
@(private = "file")
tab_title :: proc(tab: Tab) -> string {
	if tab == .Console {
		return "Console: typing goes to the UART (Esc: stop)" if console_focused else "Console (click to type)"
	}
	return tab_titles[tab]
}

@(private = "file")
draw_tab :: proc(session: ^Session, tab: Tab) {
	switch tab {
	case .Source:
		source_tab(session)
	case .Disassembly:
		disassembly(session)
	case .Registers:
		registers(session)
	case .Csrs:
		csrs(session)
	case .Memory:
		memory_tab(session)
	case .Stack:
		stack_tab(session)
	case .Paging:
		paging_tab(session)
	case .Devices:
		devices_tab(session)
	case .Encoding:
		encoding_panel()
	case .Path:
		path_tab(session)
	case .Console:
		console_tab(session)
	}
}

// Last frame's box of panel `panel`, if it was laid out.
panel_box :: proc(panel: Panel) -> (clay.BoundingBox, bool) {
	area := clay.GetElementData(clay.ID(panel_ids[panel]))
	return area.boundingBox, area.found
}
