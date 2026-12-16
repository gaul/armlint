// Integration fixture for check_movprfx_self.

    .arch armv8.2-a+sve
    .text
    .globl  _main
    .p2align 2
_main:
    // Positives:
    // 1) Unpredicated.
    movprfx z0, z0                  // -> delete
    add     z0.b, p0/m, z0.b, z1.b

    // 2) Merging: the active elements are copied onto themselves and
    //    the others kept.
    movprfx z3.s, p2/m, z3.s        // -> delete
    add     z3.s, p2/m, z3.s, z1.s

    // Negatives:
    // N1) Zeroing: the inactive elements are cleared.
    movprfx z3.s, p2/z, z3.s
    add     z3.s, p2/m, z3.s, z1.s

    // N2) Another source.
    movprfx z0, z7
    add     z0.b, p0/m, z0.b, z1.b

    ret
