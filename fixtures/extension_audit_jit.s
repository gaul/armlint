// Integration fixture for the -z extension audit on JIT code (via the
// sidecar .flags file, which names -m v8): a call that does not return
// must not carry its path's state into the code that follows it.

    .text
    .globl  _trap_row
    .p2align 2
_trap_row:
    // Clean: the 64-bit truncation is spilled only on the path that
    // traps. The path that goes on spills a 32-bit one to the same
    // slot, and the out-of-line code after the row of traps returns
    // to it. Without the row's calls ending their paths, the reload
    // would be the 64-bit write, compared as 32 bits and indexed.
    fcvtzs  x1, d0
    str     x1, [sp, #8]
    cbz     x2, 3f
    fcvtzs  w1, d0
    str     x1, [sp, #8]
    cbnz    x3, 4f
1:  ldr     x4, [sp, #8]
    cmp     w4, w5
    b.hs    2f
    ldr     w0, [x0, x4, lsl #2]
2:  ret
3:  bl      _trap
    bl      _trap
4:  add     x6, x6, #1
    b       1b

_trap:
    brk     #0
