// Integration fixture for the -a align audit (via the sidecar .flags
// file): an STP of two X registers through SP at an offset of 8
// modulo 16, which lies across a 16-byte boundary because SP is
// 16-byte aligned.

    .text
    .globl  _main
    .p2align 2
_main:
    sub     sp, sp, #64
    // The headline shape, and the zero register as one of the two.
    stp     x19, x20, [sp, #8]
    stp     x21, xzr, [sp, #40]

    // Negative: an aligned pair.
    stp     x22, x23, [sp, #16]

    // Negative: a base whose alignment is not known.
    stp     x1, x2, [x0, #8]

    // Negative: W and D pairs, and a load.
    stp     w3, w4, [sp, #56]
    stp     d0, d1, [sp, #24]
    ldp     x5, x6, [sp, #8]

    add     sp, sp, #64
    ret
