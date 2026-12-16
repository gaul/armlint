// Integration fixture for check_ptest_redundant.

    .arch armv8.2-a+sve
    .text
    .globl  _main
    .p2align 2
_main:
    // Positives (the first instruction already set NZCV to the test
    // of its result under its governing predicate):
    // 1) A flag-setting predicate logical.
    ands    p1.b, p0/z, p2.b, p3.b
    ptest   p0, p1.b                // -> delete
    b.ne    1f

    // 2) A break.
    brkbs   p1.b, p9/z, p2.b
    ptest   p9, p1.b                // -> delete
    b.ne    1f

    // 3) A byte compare.
    cmpeq   p1.b, p0/z, z1.b, z2.b
    ptest   p0, p1.b                // -> delete
    b.ne    1f

    // 4) PFIRST and byte PNEXT.
    pfirst  p1.b, p0, p1.b
    ptest   p0, p1.b                // -> delete
    b.mi    1f
    pnext   p1.b, p0, p1.b
    ptest   p0, p1.b                // -> delete
    b.ne    1f

    // 5) RDFFRS.
    rdffrs  p1.b, p0/z
    ptest   p0, p1.b                // -> delete
    b.ne    1f

    // 6) PTRUES tests its result under itself, at any element size.
    ptrues  p1.d, vl8
    ptest   p1, p1.b                // -> delete
    b.ne    1f

    // Negatives:
    // N1) Another governing predicate, or another predicate tested.
    ands    p1.b, p0/z, p2.b, p3.b
    ptest   p2, p1.b
    b.ne    1f
    ands    p1.b, p0/z, p2.b, p3.b
    ptest   p0, p2.b
    b.ne    1f

    // N2) The instruction overwrote its governing predicate.
    ands    p0.b, p0/z, p2.b, p3.b
    ptest   p0, p0.b
    b.ne    1f

    // N3) Wider elements: the compare tested one bit of p0 per
    //     halfword, the PTEST tests every bit.
    cmpeq   p1.h, p0/z, z1.h, z2.h
    ptest   p0, p1.b
    b.ne    1f
    pnext   p1.h, p0, p1.h
    ptest   p0, p1.b
    b.ne    1f

    // N4) BRKNS and WHILELO test under an all-true predicate.
    brkns   p1.b, p0/z, p2.b, p1.b
    ptest   p0, p1.b
    b.ne    1f
    whilelo p1.b, x0, x1
    ptest   p0, p1.b
    b.ne    1f

    // N5) Not adjacent.
    ands    p1.b, p0/z, p2.b, p3.b
    nop
    ptest   p0, p1.b
    b.ne    1f
    nop
1:
    ret
