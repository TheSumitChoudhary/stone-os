.text
.global stone_millis
stone_millis:
    mrs x0,cntvct_el0
    mrs x1,cntfrq_el0
    mov x2,#1000
    mul x0,x0,x2
    udiv x0,x0,x1
    ret
.global sys_now
.set sys_now,stone_millis
.global stone_random
stone_random:
    mrs x0,cntvct_el0
    eor x0,x0,x0,ror #17
    ret
.global stone_read32,stone_write32,stone_barrier
stone_read32: ldr w0,[x0]; ret
stone_write32: str w1,[x0]; ret
stone_barrier: dmb sy; ret
.global stone_shutdown
stone_shutdown:
    mov x1,x0
    movz x0,#8
    movk x0,#0x8400,lsl #16
    cbnz x1,2f
    hvc #0
    b 1f
2:  smc #0
1:  wfe
    b 1b
.global stone_el,stone_esr,stone_spsr,stone_far,stone_elr
stone_el: mrs x0,CurrentEL; ret
stone_esr: mrs x0,esr_el1; ret
stone_spsr: mrs x0,spsr_el1; ret
stone_far: mrs x0,far_el1; ret
stone_elr: mrs x0,elr_el1; ret
.global stone_mmu
stone_mmu:
    ldr x0,=root_table
    msr ttbr0_el1,x0
    mov x1,#255
    msr mair_el1,x1
    ldr x1,=0x993519
    msr tcr_el1,x1
    dsb sy
    isb
    tlbi vmalle1
    dsb sy
    isb
    mrs x1,sctlr_el1
    orr x1,x1,#1
    orr x1,x1,#4
    orr x1,x1,#0x1000
    msr sctlr_el1,x1
    isb
    ret
.global stone_enter_user
stone_enter_user:
    ldr x0,=0x40800000
    msr sp_el0,x0
    ldr x0,=0x40400000
    msr elr_el1,x0
    mov x0,#0x3c0
    msr spsr_el1,x0
    isb
    eret
.section .rodata
.balign 4096
root_table: .quad io_table+3, ram_table+3
    .zero 4080
.balign 4096
io_table:
    .zero 72*8
    .quad 0x0060000009000405
    .zero 7*8
    .quad 0x006000000a000405
    .zero (512-81)*8
.balign 4096
ram_table:
    .quad 0x0040000040000781,0x0060000040200701,0x00200000404007c1,0x0060000040600741
    .zero 508*8
