// Standard little-endian AArch64 Image. All runtime addresses are PC-relative.
.section .text.boot,"ax"
.global _start
_start:
    b enter
    .long 0
    .quad 0x80000
    .quad __image_size
    .quad 8                     // Relocatable at a 2 MiB-aligned base + text_offset.
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .long 0
.global stone_boot_record
stone_boot_record:
    .ascii "STONEABI"
    .long -1                    // Pending until the complete result is visible.
    .long 0                     // Architectural exception level.
enter:
    msr daifset, #15
    adrp x4, __stack_top
    add x4, x4, :lo12:__stack_top
    mov sp, x4
    mrs x5, CurrentEL
    lsr x5, x5, #2
    adr x4, stone_boot_record
    str w5, [x4, #12]
    orr x1, x1, x2
    orr x1, x1, x3
    cbnz x1, invalid
    cmp x5, #1
    b.eq inspect
    cmp x5, #2
    b.ne invalid
inspect:
    bl stone_inspect_tree
    b finish
invalid:
    mov w0, #0
    b finish
.global stone_panic
stone_panic:
    mov w0, #4
finish:
    adr x4, stone_boot_record
    str w0, [x4, #8]
    dsb sy
park:
    wfe
    b park
