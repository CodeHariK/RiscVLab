/* Where a test program goes: its code and data from RAM_BASE
   (0x80000000), where tinyemu starts it. (ld's default layout would put
   the ELF headers in the page below, outside RAM.) The C programs put
   crt0 first, so its _start is at 0x80000000; gcc's small-data sections
   (.sdata ...) go with the others.

   Three segments, so each has only its own permissions: the code (read,
   execute), read-only data (strings) and data. The loader takes the
   code's range from the executable one, so the debugger's Disassembly
   shows code only, not a string's bytes read as instructions. A
   fourth holds a paging test's page tables, at 0x80100000. */
ENTRY(_start)
PHDRS
{
  text PT_LOAD FLAGS(5);   /* R X */
  rodata PT_LOAD FLAGS(4); /* R */
  data PT_LOAD FLAGS(6);   /* R W */
  tables PT_LOAD FLAGS(6); /* R W: page tables a test writes as data */
}
SECTIONS
{
  . = 0x80000000;
  .text : { *(.text*) } :text
  .rodata : { *(.rodata*) *(.srodata*) } :rodata
  .data : { *(.data*) *(.sdata*) } :data
  .bss : { *(.bss*) *(.sbss*) } :data
  /* A paging test's page tables (and pages), written by the assembler as
     data in a .tables section: at a fixed address, so each entry is a
     constant ((physical address >> 2) | flags) the test can spell out. */
  .tables 0x80100000 : { *(.tables) } :tables
}
