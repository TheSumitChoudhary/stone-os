ENTRY(_start)
PHDRS { text PT_LOAD FLAGS(5); data PT_LOAD FLAGS(6); }
SECTIONS {
  . = 0x40080000;
  .text : { KEEP(*(.text.native)) KEEP(*(.text.boot)) *(.text .text.*) } :text
  .rodata : { *(.rodata .rodata.*) } :text
  ASSERT(. < 0x40200000, "kernel text exceeds its read-only block")
  . = 0x40200000;
  .data : { *(.data .data.* .got .got.*) } :data
  .native_tables (NOLOAD) : { *(.native.tables) } :data
  .bss (NOLOAD) : { . = ALIGN(16); __bss = .; *(.bss .bss.* COMMON); . = ALIGN(16); __bss_end = .; . += 0x40000; __stack_top = .; } :data
  ASSERT(. < 0x40400000, "kernel data exceeds its private block")
  /DISCARD/ : { *(.eh_frame* .comment .note*) }
}
