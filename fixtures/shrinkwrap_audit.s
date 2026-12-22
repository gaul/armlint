// Integration fixture for the -a shrinkwrap audit (via the sidecar
// .flags file): a return some path reaches having saved callee-saved
// registers and used none of them. Each function has a branch in it,
// because straight-line code may be an outlined fragment and is not
// judged.

    .text
    .globl  _early
    .p2align 2
_early:
    // The headline shape: two registers saved, then a test that leaves
    // before either is used.
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    cbz     x0, 1f
    mov     x19, x0
    mov     x20, x1
    bl      9f
    add     x0, x19, x20
1:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret                         // flagged

    .globl  _used
_used:
    // Clean: every path writes the register before it returns.
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
    cbz     x0, 1f
    bl      9f
1:  mov     x0, x19
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

    .globl  _wrapped
_wrapped:
    // Clean: shrink-wrapped already, the save after the early exit.
    cbz     x0, 1f
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
    bl      9f
    mov     x0, x19
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
1:  ret

    .globl  _read
_read:
    // Clean: the early path reads the register, which is a use.
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    cbz     x0, 1f
    mov     x19, x0
    bl      9f
1:  mov     x0, x19
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

    .globl  _partner
_partner:
    // Clean: x20 is never used, but it shares its store with x19,
    // which every path uses, and costs nothing.
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    mov     x19, x0
    cbz     x0, 1f
    bl      9f
1:  mov     x0, x19
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

    .globl  _two
_two:
    // Two early exits, each a return of its own.
    stp     x29, x30, [sp, #-32]!
    str     x21, [sp, #16]
    cbz     x0, 1f
    cbz     x1, 2f
    mov     x21, x0
    bl      9f
    mov     x0, x21
    ldr     x21, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret
1:  ldr     x21, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret                         // flagged
2:  mov     w0, #1
    ldr     x21, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret                         // flagged

    .globl  _helper
_helper:
9:  cbz     x0, 1f
    mov     w0, #0
1:  ret
