// Integration fixture for check_ptest_fold.

    .arch armv8.2-a+sve
    .text
    .globl  _main
    .p2align 2
_main:
    // Positives (the flag-setting form ends with the PTEST's test):
    // 1) Predicate logicals.
    and     p1.b, p0/z, p2.b, p3.b
    ptest   p0, p1.b                // -> ands p1.b, p0/z, p2.b, p3.b
    b.ne    1f
    nand    p1.b, p0/z, p2.b, p3.b
    ptest   p0, p1.b                // -> nands p1.b, p0/z, p2.b, p3.b
    b.ne    1f
    orr     p12.b, p15/z, p13.b, p14.b
    ptest   p15, p12.b              // -> orrs p12.b, p15/z, p13.b, p14.b
    b.ne    1f

    // 2) Breaks.
    brkb    p1.b, p0/z, p2.b
    ptest   p0, p1.b                // -> brkbs p1.b, p0/z, p2.b
    b.ne    1f
    brkpa   p1.b, p0/z, p2.b, p3.b
    ptest   p0, p1.b                // -> brkpas p1.b, p0/z, p2.b, p3.b
    b.ne    1f

    // 3) RDFFR.
    rdffr   p1.b, p0/z
    ptest   p0, p1.b                // -> rdffrs p1.b, p0/z
    b.ne    1f

    // 4) PTRUE, tested under itself, at any element size.
    ptrue   p1.b
    ptest   p1, p1.b                // -> ptrues p1.b
    b.ne    1f
    ptrue   p1.h, vl8
    ptest   p1, p1.b                // -> ptrues p1.h, vl8
    b.ne    1f

    // Negatives:
    // N1) Another governing predicate, or another predicate tested.
    and     p1.b, p0/z, p2.b, p3.b
    ptest   p2, p1.b
    b.ne    1f
    and     p1.b, p0/z, p2.b, p3.b
    ptest   p0, p3.b
    b.ne    1f
    ptrue   p1.b
    ptest   p0, p1.b
    b.ne    1f

    // N2) The instruction overwrote its governing predicate.
    and     p0.b, p0/z, p2.b, p3.b
    ptest   p0, p0.b
    b.ne    1f

    // N3) No flag-setting form: SEL, merging BRKA, unpredicated RDFFR.
    sel     p1.b, p0, p2.b, p3.b
    ptest   p0, p1.b
    b.ne    1f
    brka    p1.b, p0/m, p2.b
    ptest   p0, p1.b
    b.ne    1f
    rdffr   p1.b
    ptest   p0, p1.b
    b.ne    1f

    // N4) BRKNS tests under an all-true predicate, not p0.
    brkn    p1.b, p0/z, p2.b, p1.b
    ptest   p0, p1.b
    b.ne    1f

    // N5) Not adjacent.
    and     p1.b, p0/z, p2.b, p3.b
    nop
    ptest   p0, p1.b
    b.ne    1f
    nop
1:
    ret
