// Integration fixture for check_rdvl_mul_fold.

    .arch armv8.2-a+sve
    .text
    .globl  _main
    .p2align 2
_main:
    // Positives (each STR uses the result, and the LDR after it
    // overwrites the register the rewrite no longer writes, which
    // proves it dead):
    // 1) Within ADDVL's range.
    mov     x16, #20
    rdvl    x17, #1
    madd    x16, x16, x17, x1       // -> addvl x16, x1, #20
    str     x16, [x5]
    ldr     x17, [x3]

    // 2) Within RDVL's range; the RDVL first.
    rdvl    x17, #1
    mov     x16, #-32
    mul     x16, x17, x16           // -> rdvl x16, #-32
    str     x16, [x5]
    ldr     x17, [x3]

    // 3) Within reach of two.
    mov     x16, #50
    rdvl    x17, #1
    mul     x16, x16, x17           // -> rdvl x16, #31 ; addvl x16, x16, #19
    str     x16, [x5]
    ldr     x17, [x3]
    mov     x16, #-36
    rdvl    x17, #1
    madd    x16, x16, x17, x1       // -> addvl x16, x1, #-32 ; addvl x16, x16, #-4
    str     x16, [x5]
    ldr     x17, [x3]

    // 4) A power-of-two multiple: VIXL's shape for [sp, #100, mul vl].
    mov     x16, #100
    rdvl    x17, #1
    mul     x16, x16, x17           // -> rdvl x16, #25 ; lsl x16, x16, #2
    add     x16, sp, x16
    ld1b    z0.b, p0/z, [x16]
    str     x16, [x5]
    ldr     x17, [x3]
    mov     x16, #496
    rdvl    x17, #1
    madd    x16, x16, x17, x1       // -> rdvl x16, #31 ; add x16, x1, x16, lsl #4
    str     x16, [x5]
    ldr     x17, [x3]

    // 5) The RDVL's own multiplier counts.
    mov     w16, #10
    rdvl    x17, #2
    madd    x16, x17, x16, x2       // -> addvl x16, x2, #20
    str     x16, [x5]
    ldr     x17, [x3]

    // Negatives:
    // N1) No one- or two-instruction form: VIXL's [x1, #300, mul vl].
    mov     x16, #300
    rdvl    x17, #1
    madd    x16, x16, x17, x1
    str     x16, [x5]
    ldr     x17, [x3]

    // N2) The vector length is read again.
    mov     x16, #20
    rdvl    x17, #1
    mul     x16, x16, x17
    add     x0, x17, #1
    str     x16, [x5]
    ldr     x17, [x3]

    // N3) The destination is neither source, so two registers would
    //     have to be dead.
    mov     x16, #20
    rdvl    x17, #1
    madd    x4, x16, x17, x1
    str     x16, [x5]
    ldr     x17, [x3]
    ldr     x16, [x3]

    // N4) The addend is the vector length.
    mov     x16, #20
    rdvl    x17, #1
    madd    x16, x16, x17, x17
    str     x16, [x5]
    ldr     x17, [x3]

    // N5) A 32-bit product.
    mov     x16, #20
    rdvl    x17, #1
    mul     w16, w16, w17
    str     x16, [x5]
    ldr     x17, [x3]

    ret
