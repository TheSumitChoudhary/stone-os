.section .text.entry,"ax"
.global _start
_start:
#ifdef ISOLATION_TEST
    mov x0, #0
    mov x1, #10
    svc #0
    ldr x0, =0x40080000
    ldr xzr, [x0]
#endif
    bl stone_shell
1:  b 1b
.text
.global stone_syscall
stone_syscall:
    svc #0
    ret
