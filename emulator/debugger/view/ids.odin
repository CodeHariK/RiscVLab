package view

// Ids of the clickable elements: the view draws them, and the input
// handling (input.odin, modal_input.odin) checks for clicks on them.

BUTTON_ID_RESET :: "ResetButton"
BUTTON_ID_PREV :: "PrevButton"
BUTTON_ID_NEXT :: "NextButton"
BUTTON_ID_RUN :: "RunButton"
// Disassembly lines: "CodeLine" with the line's number (tab_disassembly.odin).
CODE_LINE_ID :: "CodeLine"
BUTTON_ID_THEME :: "ThemeButton"
BUTTON_ID_RESET_LAYOUT :: "ResetLayoutButton"
BUTTON_ID_DOCS :: "DocsButton"
BUTTON_ID_PROGRAMS :: "ProgramsButton"
// The tab buttons' ids are tab_ids (panel.odin).
TAB_ID_MEMORY_WORDS :: "MemoryWordsTab"
TAB_ID_MEMORY_BYTES :: "MemoryBytesTab"
