// Integration fixture for the -z extension audit (via the sidecar
// .flags file): definitions whose readers disagree on their width.

    .text
    .globl  _checked
    .p2align 2
_checked:
    // The headline shape: a 64-bit truncation of a double, bounded at
    // 32 bits and used as a 64-bit index.
    fcvtzs  x1, d0              // flagged: checked
    cmp     w1, w2
    b.hs    1f
    ldr     w0, [x0, x1, lsl #2]
1:  ret

    .globl  _narrow
_narrow:
    // Clean: the 32-bit truncation zeroes the upper half.
    fcvtzs  w1, d0
    cmp     w1, w2
    b.hs    1f
    ldr     w0, [x0, x1, lsl #2]
1:  ret

    .globl  _extended
_extended:
    // Clean: the address extends the index itself.
    fcvtzs  x1, d0
    cmp     w1, w2
    b.hs    1f
    ldr     w0, [x0, w1, uxtw #2]
1:  ret

    .globl  _spilled
_spilled:
    // The value crosses a call in a frame slot, and its address is
    // formed by an ADD.
    ldr     x1, [x3]            // flagged: checked
    str     x1, [sp, #8]
    bl      9f
    ldr     x5, [sp, #8]
    cmp     w5, w2
    b.hs    1f
    add     x6, x0, x5, lsl #3
    ldr     x0, [x6, #16]
1:  ret

    .globl  _phi
_phi:
    // One path zero-extends and the other truncates at 64 bits.
    cbz     x9, 1f
    mov     w1, w4
    b       2f
1:  fcvtzs  x1, d0              // flagged: checked
2:  cmp     w1, w2
    b.hs    3f
    ldrb    w0, [x0, x1]
3:  ret

    .globl  _bounded
_bounded:
    // A 64-bit compare saw the whole value first: an index, not a
    // checked one.
    fcvtzs  x1, d0              // flagged: index
    cmp     x1, x7
    b.hs    1f
    cmp     w1, w2
    b.hs    1f
    ldr     w0, [x0, x1, lsl #2]
1:  ret

    .globl  _pushed
_pushed:
    // Carried through a push, a call and a pop into another register.
    fcvtzs  x1, d0              // flagged: checked
    stp     x1, x2, [sp, #-16]!
    bl      9f
    ldp     x4, x2, [sp], #16
    cmp     w4, w2
    b.hs    1f
    ldr     w0, [x0, x4, lsl #2]
1:  ret

    .globl  _base
_base:
    // A loaded pointer whose low half is also compared.
    ldr     x1, [x0]            // flagged: base
    cmp     w1, #7
    b.eq    1f
    ldr     w0, [x1, #4]
1:  ret

    .globl  _operand
_operand:
    // Read at both widths, neither as an address.
    madd    x1, x0, x2, x3      // flagged: arith
    add     w4, w1, #1
    cmp     x1, x5
    csel    w0, w4, w0, lo
    ret

    .globl  _signed
_signed:
    // One reader sign-extends the 32-bit value; the other takes it
    // zero-extended.
    sub     w1, w1, #1          // flagged: signed
    ldr     w2, [x0, w1, sxtw #2]
    ldr     w3, [x0, x1, lsl #2]
    add     w0, w2, w3
    ret

    .globl  _signed_bound
_signed_bound:
    // Clean: the compare of the sign-extended value against an
    // unsigned bound proves it non-negative.
    sub     w1, w1, #1
    cmp     x5, w1, sxtw
    b.ls    1f
    smull   x6, w1, w7
    ldr     w3, [x0, x1, lsl #2]
    add     x0, x6, x3
1:  ret

    .globl  _sxtw
_sxtw:
    // Clean: the sign-extension writes the register the address uses.
    sub     w1, w1, #1
    sxtw    x1, w1
    ldr     w0, [x0, x1, lsl #2]
    ret

    .globl  _counter
_counter:
    // Clean: a counter widened to 64 bits and compared as the int it
    // was declared, but stepped from zero, stays extended.
    mov     x8, #0
1:  ldr     w9, [x0, x8, lsl #2]
    add     w10, w10, w9
    add     x8, x8, #1
    cmp     w8, w1
    b.lt    1b
    mov     w0, w10
    ret

9:  ret

    .globl  _sentinel
_sentinel:
    // Not checked: the 32-bit compare tests for one value and bounds
    // nothing, so the definition is an index finding.
    fcvtzs  x1, d0              // flagged: index
    cmp     w1, w2
    b.eq    1f
    ldr     w0, [x0, x1, lsl #2]
1:  ret

    .globl  _sxtw_bound
_sxtw_bound:
    // Clean: SXTW and an ordered 64-bit compare of the result is the
    // same proof, the bounds check of a typed array.
    sub     w1, w1, #1
    sxtw    x5, w1
    cmp     x5, x6
    b.hs    1f
    ldr     w0, [x0, x1, lsl #2]
1:  ret

    .globl  _unsigned_bound
_unsigned_bound:
    // Clean: an unsigned 32-bit bound is the check the address relies
    // on, whatever else reads the value as signed.
    sub     w1, w1, #1
    cmp     w1, w2
    b.hs    1f
    smull   x6, w1, w7
    ldr     w3, [x0, x1, lsl #2]
    add     x0, x6, x3
1:  ret

    .globl  _masked
_masked:
    // Clean: a mask, an unsigned field or a byte leaves bit 31 clear,
    // where the two extensions agree.
    and     w1, w1, #0x7f
    lsr     w2, w2, #3
    ldrb    w3, [x0]
    sxtw    x5, w1
    sxtw    x6, w2
    sxtw    x7, w3
    ldr     w4, [x0, x1, lsl #2]
    ldr     w8, [x0, x2, lsl #2]
    ldr     w9, [x0, x3, lsl #2]
    add     x0, x5, x6
    ret

    .globl  _checked_later
_checked_later:
    // Not checked: the compare does not reach the index use, which
    // came first. The definition is an index finding.
    fcvtzs  x1, d0              // flagged: index
    ldr     w0, [x0, x1, lsl #2]
    cmp     w1, w2
    b.hs    1f
    add     w0, w0, #1
1:  ret

    .globl  _checked_reload
_checked_reload:
    // The compare reaches the index use through a spill, a reload and
    // an address formed by a shift.
    fcvtzs  x1, d0              // flagged: checked
    str     x1, [sp, #8]
    cmp     w1, w2
    b.hs    1f
    ldr     x3, [sp, #8]
    lsl     x4, x3, #2
    add     x4, x4, #8
    ldr     w0, [x0, x4]
1:  ret
