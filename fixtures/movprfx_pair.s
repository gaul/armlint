// Integration fixture for check_movprfx_pair (-a correctness, see
// fixtures/movprfx_pair.flags). Assemblers refuse the UNPREDICTABLE
// pairs, so both instructions of each are words.

    .arch armv8.2-a+sve
    .text
    .globl  _main
    .p2align 2
_main:
    // Positives:
    // 1) The next instruction is not an SVE one.
    .inst   0x0420bce0              // movprfx z0, z7
    add     x0, x1, x2

    // 2) It writes another register.
    .inst   0x0420bce0              // movprfx z0, z7
    .inst   0x04000041              // add z1.b, p0/m, z1.b, z2.b

    // 3) It reads the destination through its other operand.
    .inst   0x0420bce0              // movprfx z0, z7
    .inst   0x04000000              // add z0.b, p0/m, z0.b, z0.b

    // 4) Its governing predicate is not the prefix's.
    .inst   0x041124e0              // movprfx z0.b, p1/m, z7.b
    .inst   0x04000020              // add z0.b, p0/m, z0.b, z1.b

    // 5) Its element size is not the prefix's.
    .inst   0x041024e0              // movprfx z0.b, p1/z, z7.b
    .inst   0x04400420              // add z0.h, p1/m, z0.h, z1.h

    // 6) It is another prefix.
    .inst   0x0420bce0              // movprfx z0, z7
    .inst   0x0420bce0              // movprfx z0, z7
    add     z0.b, z0.b, #1

    // Negatives:
    // N1) Unpredicated prefix, any predicate and size.
    movprfx z0, z7
    add     z0.h, p1/m, z0.h, z1.h

    // N2) Predicated prefix, same predicate and size.
    movprfx z0.b, p1/m, z7.b
    add     z0.b, p1/m, z0.b, z1.b
    movprfx z0.d, p1/z, z7.d
    fadd    z0.d, p1/m, z0.d, z1.d

    // N3) Unary and ternary operations.
    movprfx z0, z7
    neg     z0.b, p1/m, z1.b
    movprfx z0, z7
    mla     z0.b, p0/m, z1.b, z2.b

    ret
