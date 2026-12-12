package tinydbg

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import ui "../../emulator/debugger/ui"

// tinydbg remembers the theme, the tab each panel shows, the Memory
// tab's layout, Disassembly's Real / Shorthand and the last program
// opened, in the user's config folder (~/Library/Application Support/TinyLab/tinydbg.json on
// macOS), not in the repository:
//
//   {
//     "theme": "Dark",
//     "selected_tab": {"Code": "Source", "Registers": "Registers", ...},
//     "last_program": "/.../TinyLab/build/tests/t3c_iret.elf"
//   }
//
// Loaded once at startup (settings_load); saved (settings_save) when the
// theme or the tab changes and when a program is opened. The theme is written by
// name; a field missing from the file keeps its default, and unknown ones
// are ignored, so files from older or newer builds load.

// False for scripted runs (--steps, --back, --screenshot): a picture
// taken for testing mustn't change what the user's next run opens.
saving := true

SETTINGS_FOLDER :: "TinyLab"
SETTINGS_FILE :: "tinydbg.json"

Saved_Settings :: struct {
	theme:        ui.Theme_Choice,
	selected_tab: [Panel]Tab,
	memory_layout: Memory_Layout,
	disasm_short:  bool,
	last_program: string,
}

// The settings file's path; "" if the config folder is unknown.
@(private = "file")
settings_path :: proc() -> string {
	config, error := os.user_config_dir(context.temp_allocator)
	if error != nil {
		return ""
	}
	path, join_error := filepath.join({config, SETTINGS_FOLDER, SETTINGS_FILE}, context.temp_allocator)
	if join_error != nil {
		return ""
	}
	return path
}

// Reads the file and sets the theme. Returns the last program's path
// ("" if none was saved, in the temp allocator); the caller opens it if
// it is still there.
settings_load :: proc() -> (last_program: string) {
	path := settings_path()
	if path == "" {
		return ""
	}
	data, read_error := os.read_entire_file(path, context.temp_allocator)
	if read_error != nil {
		return "" // the first run: nothing saved yet
	}
	saved := Saved_Settings{theme = ui.settings.theme, selected_tab = selected_tab, memory_layout = memory_layout, disasm_short = disasm_short}
	if error := json.unmarshal(data, &saved, allocator = context.temp_allocator); error != nil {
		fmt.eprintfln("tinydbg: ignoring %s: %v", path, error)
		return ""
	}
	ui.settings.theme = saved.theme
	memory_layout = saved.memory_layout
	disasm_short = saved.disasm_short
	for tab, panel in saved.selected_tab {
		if tab_panel(tab) == panel {
			selected_tab[panel] = tab // a tab its panel has (else the default)
		}
	}
	return saved.last_program
}

// Writes the current settings. Failing only loses them for next time, so
// it is reported and otherwise ignored.
settings_save :: proc(session: ^Session) {
	if !saving {
		return
	}
	path := settings_path()
	if path == "" {
		return
	}
	saved := Saved_Settings{
		theme         = ui.settings.theme,
		selected_tab  = selected_tab,
		memory_layout = memory_layout,
		disasm_short  = disasm_short,
		last_program  = session.path,
	}
	data, marshal_error := json.marshal(saved, {pretty = true, use_enum_names = true}, context.temp_allocator)
	if marshal_error != nil {
		return
	}
	os.make_directory_all(filepath.dir(path))
	if error := os.write_entire_file(path, data); error != nil {
		fmt.eprintfln("tinydbg: cannot save the settings to %s: %v", path, error)
	}
}
