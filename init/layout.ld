ENTRY(_start)
PHDRS { text PT_LOAD FLAGS(5); data PT_LOAD FLAGS(6); }
SECTIONS {
  . = 0x40400000;
  .text : { KEEP(*(.text.entry)) *(.text .text.*) } :text
  .rodata : { *(.rodata .rodata.*) } :text
  ASSERT(. < 0x40600000, "init code exceeds its executable block")
  . = 0x40600000;
  .data : { *(.data .data.* .got .got.*) } :data
  .bss (NOLOAD) : { *(.bss .bss.* COMMON) } :data
  ASSERT(. < 0x40700000, "init data overlaps its stack")
  /DISCARD/ : { *(.eh_frame* .comment .note*) }
}
