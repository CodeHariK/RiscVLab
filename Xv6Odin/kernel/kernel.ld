/* Where the kernel's parts go in memory: xv6's kernel/kernel.ld.
 *
 * entry.S's _entry first, at 0x80000000, where the emulator (and qemu
 * -kernel) starts every hart. Then code, read-only data, data and bss,
 * each 16-byte aligned. `etext` (end of code) and `end` (end of the
 * kernel: the page allocator hands out the RAM after it) are for the
 * kernel to use. The trampoline page ends the code. */

OUTPUT_ARCH( "riscv" )
ENTRY( _entry )

SECTIONS
{
  . = 0x80000000;

  .text : {
    *(.text.entry)
    *(.text .text.*)
    /* trampoline.S: a page of its own, mapped at the top of every
       address space (TRAMPOLINE). KEEP: only its address is used. */
    . = ALIGN(0x1000);
    _trampoline = .;
    KEEP(*(trampsec))
    . = ALIGN(0x1000);
    ASSERT(. - _trampoline == 0x1000, "error: trampoline larger than one page");
    PROVIDE(etext = .);
  }

  .rodata : {
    . = ALIGN(16);
    *(.srodata .srodata.*)
    . = ALIGN(16);
    *(.rodata .rodata.*)
  }

  .data : {
    . = ALIGN(16);
    *(.sdata .sdata.*)
    . = ALIGN(16);
    *(.data .data.*)
  }

  .bss : {
    . = ALIGN(16);
    *(.sbss .sbss.*)
    . = ALIGN(16);
    *(.bss .bss.*)
  }

  PROVIDE(end = .);
}
