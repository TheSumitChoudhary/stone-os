.text
.global memcpy,memmove,memset,memcmp,strlen
memmove:
    cmp x0,x1
    b.ls memcpy
    cbz x2,2f
1:  sub x2,x2,#1
    ldrb w3,[x1,x2]
    strb w3,[x0,x2]
    cbnz x2,1b
2:  ret
memcpy:
    mov x3,x0
    cbz x2,2f
1:  ldrb w4,[x1],#1
    strb w4,[x3],#1
    subs x2,x2,#1
    b.ne 1b
2:  ret
memset:
    mov x3,x0
    cbz x2,2f
1:  strb w1,[x3],#1
    subs x2,x2,#1
    b.ne 1b
2:  ret
memcmp:
    cbz x2,2f
1:  ldrb w3,[x0],#1
    ldrb w4,[x1],#1
    subs w5,w3,w4
    b.ne 3f
    subs x2,x2,#1
    b.ne 1b
2:  mov w0,#0
    ret
3:  mov w0,w5
    ret
strlen: mov x1,x0
1: ldrb w2,[x1],#1
   cbnz w2,1b
   sub x0,x1,x0
   sub x0,x0,#1
   ret

/* The Ubuntu toolchain emits these checked primitives even in a freestanding link. */
.global __memcpy_chk,__memmove_chk,__memset_chk
__memcpy_chk:
    cmp x2,x3
    b.hi stone_panic
    b memcpy
__memmove_chk:
    cmp x2,x3
    b.hi stone_panic
    b memmove
__memset_chk:
    cmp x2,x3
    b.hi stone_panic
    b memset
