// MOV + ADD/SUB of the sign bit foldable to EOR: adding or subtracting
// 2^(width-1) flips the top bit and nothing else, and the sign bit is
// a bitmask immediate.
//
// _resume is the shape Kotlin's coroutine state machines leave in
// every suspend function, `label -= Integer.MIN_VALUE` behind a test
// of the bit. _add adds the bit, the constant's register overwritten
// later, and _x64 subtracts the X sign bit.
//
// No finding: _live reads the constant again, _subs sets the flags of
// the difference, _minuend subtracts from the constant, and _wide adds
// 0x80000000 to an X register, where it is not the sign bit.

    .text
    .globl  _resume
    .p2align 2
_resume:
    ldr     w6, [x5, #0x28]
    tbz     w6, #31, 0f
    mov     w0, #0x80000000
    sub     w0, w6, w0
    str     w0, [x5, #0x28]
0:
    ret

    .globl  _add
    .p2align 2
_add:
    mov     w9, #0x80000000
    add     w0, w1, w9
    mov     x9, #0
    ret

    .globl  _x64
    .p2align 2
_x64:
    mov     x9, #0x8000000000000000
    sub     x0, x1, x9
    mov     x9, #0
    ret

    .globl  _live
    .p2align 2
_live:
    mov     w9, #0x80000000
    add     w0, w1, w9
    add     w0, w0, w9, lsr #1
    mov     x9, #0
    ret

    .globl  _subs
    .p2align 2
_subs:
    mov     w9, #0x80000000
    subs    w0, w1, w9
    mov     x9, #0
    ret

    .globl  _minuend
    .p2align 2
_minuend:
    mov     w9, #0x80000000
    sub     w0, w9, w1
    mov     x9, #0
    ret

    .globl  _wide
    .p2align 2
_wide:
    mov     w9, #0x80000000
    add     x0, x1, x9
    mov     x9, #0
    ret
