// Firmware enters with the MMU off, x0=DTB, x1..x3=0. All references
// before the virtual branch are PC-relative, including the Ada decoder.
.section .text.native,"ax"
.global stone_image_start
stone_image_start:
    b native_entry
    .long 0
    .quad 0x80000, 0x780000, 8
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .long 0
    .ascii "STONEKRN"
native_entry:
    msr daifset, #15
    orr x1, x1, x2
    orr x1, x1, x3
    cbnz x1, stone_native_park
    mrs x23, CurrentEL
    cmp x23, #8
    b.eq from_el2
    cmp x23, #4
    b.ne stone_native_park
    b early_el1
from_el2:
    mov x1, #0x80000000           // EL1 is AArch64, stage 2 disabled
    msr hcr_el2, x1
    msr cptr_el2, xzr
    mov x1, #3
    msr cnthctl_el2, x1
    msr cntvoff_el2, xzr
    ldr w1, =0x30d00800           // architectural RES1 bits, MMU and caches off
    msr sctlr_el1, x1
    adr x1, early_el1
    msr elr_el2, x1
    mov x1, #0x3c5                // EL1h, exceptions masked
    msr spsr_el2, x1
    eret
early_el1:
    adr x1, native_vectors
    msr vbar_el1, x1
    isb
    mrs x1, id_aa64mmfr0_el1
    ubfx x1, x1, #28, #4          // TGran4 = 0xf if 4 KiB pages are unavailable.
    cmp x1, #15
    b.eq stone_native_park
    msr spsel, #1
    adrp x1, __stack_top
    add x1, x1, :lo12:__stack_top
    mov sp, x1
    bl stone_native_profile
    cbz w0, stone_native_park
    mov w19, w0                   // board passed to the common Ada kernel
    adr x20, stone_image_start
    sub x20, x20, #0x80, lsl #12
    adrp x0, native_tables
    add x0, x0, :lo12:native_tables
    mov x21, x0
    mov x1, x0
    mov x2, x20
    mov x3, x19
    bl stone_native_tables
    cmn x0, #1
    b.eq stone_native_park
    mov x22, x0
    msr ttbr0_el1, x21
    mov x0, #255
    msr mair_el1, x0
    mrs x0, id_aa64mmfr0_el1
    and x0, x0, #15
    mov x1, #2                    // 40-bit or smaller output, 39-bit VA
    cmp x0, x1
    csel x0, x0, x1, lo
    ldr x1, =0x993519
    orr x1, x1, x0, lsl #32
    msr tcr_el1, x1
    dsb sy
    isb
    tlbi vmalle1
    dsb sy
    isb
    ldr x2, =native_virtual
    mrs x1, sctlr_el1
    orr x1, x1, #1
    orr x1, x1, #4
    orr x1, x1, #0x1000
    msr sctlr_el1, x1
    isb
    br x2
native_virtual:
    ldr x1, =native_vectors
    msr vbar_el1, x1
    isb
    cbz x22, virtual_ready
    ldr x1, =native_tables
    sub x22, x22, #1
    str xzr, [x1, x22, lsl #3]
    dsb ishst
    tlbi vmalle1
    dsb ish
    isb
virtual_ready:
    b stone_kernel_start
.global stone_native_park
stone_native_park:
    wfe
    b stone_native_park
.ltorg
.balign 2048
native_vectors:
.rept 16
    b stone_native_park
    .balign 128
.endr

.section .native.tables,"aw",@nobits
.balign 4096
native_tables:
    .skip 5 * 4096
