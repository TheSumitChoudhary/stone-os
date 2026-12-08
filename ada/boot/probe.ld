ENTRY(_start)
SECTIONS {
    . = 0;
    .text : { KEEP(*(.text.boot)) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.* .got .got.*) }
    .bss (NOLOAD) : { *(.bss .bss.* COMMON) }
    ASSERT(SIZEOF(.bss) == 0, "probe must not depend on zeroed RAM")
    . = ALIGN(16);
    . += 0x4000;
    __stack_top = .;
    __image_size = .;
    ASSERT(stone_boot_record == 64, "unexpected diagnostic record location")
    /DISCARD/ : { *(.eh_frame* .comment .note*) }
}
