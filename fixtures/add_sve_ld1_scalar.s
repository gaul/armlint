// Integration fixture for the SVE consumers of
// check_add_ldr_register_offset.

    .arch armv8.2-a+sve
    .text
    .globl  _main
    .p2align 2
_main:
    // Positives (each trailing LDR overwrites the address register,
    // which proves it dead):
    // 1) Bytes: the index is not scaled. VIXL's shape for an offset
    //    out of the immediate form's range.
    mov     x16, #0x1234
    add     x16, x1, x16
    ld1b    z0.b, p0/z, [x16]       // -> ld1b z0.b, p0/z, [x1, x16]
    ldr     x16, [x3]

    // 2) Doublewords: the index is scaled by 8.
    add     x16, x1, x2, lsl #3
    ld1d    z0.d, p0/z, [x16]       // -> [x1, x2, lsl #3]
    ldr     x16, [x3]

    // 3) A sign-extending load scales by what is read from memory.
    add     x16, x1, x2, lsl #1
    ld1sh   z0.d, p3/z, [x16]       // -> [x1, x2, lsl #1]
    ldr     x16, [x3]

    // 4) An SP base.
    add     x16, sp, x2, lsl #2
    ld1w    z0.s, p0/z, [x16]       // -> [sp, x2, lsl #2]
    ldr     x16, [x3]

    // 5) A store.
    add     x16, x1, x2, lsl #2
    st1w    z1.s, p0, [x16]         // -> st1w z1.s, p0, [x1, x2, lsl #2]
    ldr     x16, [x3]

    // Negatives:
    // N1) The shift is not the element's: the form has no unscaled
    //     index for wider elements and no scaled one for bytes.
    add     x16, x1, x2
    ld1d    z0.d, p0/z, [x16]
    ldr     x16, [x3]
    add     x16, x1, x2, lsl #3
    ld1b    z0.b, p0/z, [x16]
    ldr     x16, [x3]

    // N2) A vector-length offset.
    add     x16, x1, x2
    ld1b    z0.b, p0/z, [x16, #1, mul vl]
    ldr     x16, [x3]

    // N3) A word index.
    add     x16, x1, w2, uxtw
    ld1b    z0.b, p0/z, [x16]
    ldr     x16, [x3]

    // N4) The address is read again.
    add     x16, x1, x2
    ld1b    z0.b, p0/z, [x16]
    ld1b    z1.b, p0/z, [x16, #1, mul vl]
    ldr     x16, [x3]

    // N5) No scalar plus scalar form: LDNF1 and LDR of a Z register.
    add     x16, x1, x2
    ldnf1b  z0.b, p0/z, [x16]
    ldr     x16, [x3]
    add     x16, x1, x2
    ldr     z0, [x16]
    ldr     x16, [x3]

    ret
