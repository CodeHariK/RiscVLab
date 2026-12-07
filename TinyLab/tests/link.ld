/* Where a test program goes: its code and data from RAM_BASE
   (0x80000000), where tinyemu starts it. (ld's default layout would put
   the ELF headers in the page below, outside RAM.) */
ENTRY(_start)
SECTIONS
{
  . = 0x80000000;
  .text : { *(.text*) }
  .rodata : { *(.rodata*) }
  .data : { *(.data*) }
  .bss : { *(.bss*) }
}
