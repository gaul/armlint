// Integration fixture for the -a fusion audit (via the sidecar .flags
// file): a compare and the conditional branch that reads it, kept
// apart by instructions that depend on neither. Cores that fuse the
// pair do so only when the two are adjacent.

    .text
    .globl  _main
    .p2align 2
_main:
    // The headline shape: one independent instruction between.
    cmp     x0, x1
    mov     x9, x3
    b.lt    9f

    // CMN and TST, immediate forms, and three instructions between:
    // the most a finding shows.
    cmn     w0, #1
    ldr     x10, [x2]
    b.eq    9f
    tst     x0, #0xff
    add     x11, x12, x13
    str     x11, [sp, #8]
    lsl     x14, x11, #2
    b.ne    9f

    // The instruction between may read what the compare reads.
    cmp     w4, w5
    add     w6, w4, w5
    b.hi    9f

    // Negative: already adjacent.
    cmp     x15, x16
    b.lt    9f

    // Negative: the instruction between writes a register the compare
    // reads, so the compare cannot move below it.
    cmp     x17, x19
    add     x19, x19, #1
    b.gt    9f

    // Negative: the instruction between reads the flags, or writes
    // them.
    cmp     x20, x21
    csel    x22, x3, x4, lt
    b.ge    9f
    tst     x23, x24
    adds    x25, x3, x4
    b.mi    9f

    // Negative: a compare of SP with a stack adjustment between.
    cmp     sp, #16
    str     x9, [sp, #-16]!
    b.lo    9f

    // Negative: shifted- and extended-register compares are not the
    // fused forms.
    cmp     x26, x27, lsl #2
    mov     x28, x2
    b.le    9f
    cmp     x26, w27, uxtw
    mov     x8, x13
    b.hs    9f

    // Negative: a flag-setting ADD that keeps its result is not a
    // compare.
    adds    x7, x0, x12
    mov     x1, x14
    b.vs    9f

    // Negative: four instructions between is past the window.
    cmn     x2, x3
    mov     x4, x15
    mov     x5, x16
    mov     x6, x17
    mov     x7, x19
    b.ls    9f

    // Negative: a branch lands between the two, so the flags the
    // branch reads may be another compare's.
    cbz     x20, 1f
    cmp     x21, #7
    mov     x22, x23
1:
    mov     x24, x25
    b.pl    9f

    // Negative: a call between leaves the flags undefined.
    cmp     x26, #3
    bl      9f
    b.vc    9f

    // The select consumers: CSEL of the compare's width, and CSET.
    cmp     w0, w1
    ldr     x9, [x2]
    csel    w3, w4, w5, lt
    cmp     w6, #9
    mov     x10, x11
    add     x12, x13, #4
    cset    w14, hi

    // Negative: already adjacent.
    cmp     x15, x16
    csel    x17, x19, x20, eq

    // Negative: only CMP fuses with a select, not CMN or TST.
    cmn     x21, #2
    mov     x22, x23
    csel    x24, x25, x26, ne
    tst     w27, #1
    mov     x28, x2
    cset    w8, ne

    // Negative: a CSEL of the other width, and the selects that are
    // not CSEL or CSET.
    cmp     w0, w1
    mov     x9, x3
    csel    x3, x4, x5, lt
    cmp     w6, w7
    mov     x22, x11
    csinc   w21, w13, w14, ge
    cmp     w23, w24
    mov     x15, x16
    csetm   w25, lo

    // Negative: a 64-bit compare, which fuses with a branch only.
    cmp     x6, x7
    mov     x26, x11
    csel    x27, x13, x14, ge
    cmp     x23, #9
    add     x26, x26, #1
    csel    x27, x27, x26, lo
9:
    ret
