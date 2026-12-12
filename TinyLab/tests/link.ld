/* Where a test program goes: its code and data from RAM_BASE
   (0x80000000), where tinyemu starts it. (ld's default layout would put
   the ELF headers in the page below, outside RAM.) The C programs put
   crt0 first, so its _start is at 0x80000000; gcc's small-data sections
   (.sdata ...) go with the others.

   Three segments, so each has only its own permissions: the code (read,
   execute), read-only data (strings) and data. The loader takes the
   code's range from the executable one, so the debugger's Disassembly
   shows code only, not a string's bytes read as instructions. */
ENTRY(_start)
PHDRS
{
  text PT_LOAD FLAGS(5);   /* R X */
  rodata PT_LOAD FLAGS(4); /* R */
  data PT_LOAD FLAGS(6);   /* R W */
}
SECTIONS
{
  . = 0x80000000;
  .text : { *(.text*) } :text
  .rodata : { *(.rodata*) *(.srodata*) } :rodata
  .data : { *(.data*) *(.sdata*) } :data
  .bss : { *(.bss*) *(.sbss*) } :data
}
