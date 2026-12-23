/*
 * Microbenchmark kernels for tools/ubench.
 *
 * A kernel is one loop: KERNEL emits the function, its prologue, the loop
 * and a table entry in the ubench_kernels section, which ubench walks at
 * start-up. To add a benchmark, write a body macro and invoke KERNEL once
 * per variant; the variants of one group are timed interleaved in a random
 * order and reported as ratios to the group's first kernel, so put the
 * baseline first.
 *
 *   KERNEL group, name, ops, flags, body[, args...]
 *
 * group, name  identifiers; the function is ub_<group>_<name>
 * ops          operations under test per loop iteration, the divisor for
 *              the reported cycles per operation
 * flags        UB_* bits from ubench.h: the ISA the body needs
 * body, args   the macro that expands to the loop body, and its arguments
 *
 * On entry to the body:
 *   x1        a page-aligned buffer; its first 8 KB are zero and writable,
 *             so a value loaded from it is 0 and an index or pointer chain
 *             through it stays where it started
 *   x9        x1 + 8192, a pattern of small nonzero words
 *   x2        64
 *   x3        1
 *   x4-x8, x10-x17
 *             0, free for scalar chains
 *   v0-v7, v16-v23
 *             loaded from the pattern
 *   v24-v31   0
 * A body that stores into the zero area must store zeros, or the kernels
 * after it would chase what it left there.
 *   x0        the loop counter: the body must not touch it
 * The flags are scratch: the loop ends in SUBS and B.NE. v8-v15 and
 * x18-x30 are not saved, so a body must leave them alone. ubench runs a
 * copy of every kernel with its loop at each offset in a 64-byte line
 * (-a), so the body must be position-independent: no literal loads and no
 * calls out. Keep the body free of loop-carried dependencies the benchmark
 * does not mean to measure, and long enough that the SUBS and B.NE are
 * noise.
 */
#include "ubench.h"

	.arch armv8-a+crypto

.macro KERNEL group, name, ops, flags, body, args:vararg
	.pushsection .rodata.str1.1,"aMS",%progbits,1
.Lg_\group\()_\name:
	.asciz "\group"
.Ln_\group\()_\name:
	.asciz "\name"
	.popsection
	.pushsection ubench_kernels,"aw",%progbits
	.balign 8
	.quad .Lg_\group\()_\name, .Ln_\group\()_\name, ub_\group\()_\name
	.quad \ops, \flags, .Lend_\group\()_\name - ub_\group\()_\name
	.popsection

	.text
	.p2align 6
	.globl ub_\group\()_\name
	.type ub_\group\()_\name, %function
ub_\group\()_\name:
	add x9, x1, #8192
	ldp q0, q1, [x9, #512]
	ldp q2, q3, [x9, #544]
	ldp q4, q5, [x9, #576]
	ldp q6, q7, [x9, #608]
	ldp q16, q17, [x9, #640]
	ldp q18, q19, [x9, #672]
	ldp q20, q21, [x9, #704]
	ldp q22, q23, [x9, #736]
	movi v24.2d, #0
	movi v25.2d, #0
	movi v26.2d, #0
	movi v27.2d, #0
	movi v28.2d, #0
	movi v29.2d, #0
	movi v30.2d, #0
	movi v31.2d, #0
	mov x2, #64
	mov x3, #1
	mov x4, #0
	mov x5, #0
	mov x6, #0
	mov x7, #0
	mov x8, #0
	mov x10, #0
	mov x11, #0
	mov x12, #0
	mov x13, #0
	mov x14, #0
	mov x15, #0
	mov x16, #0
	mov x17, #0
	/* The loop starts a 64-byte line in every kernel, so variants differ
	 * only in their bodies' own layout. */
	.p2align 6
.Lloop_\group\()_\name:
	\body \args
	subs x0, x0, #1
	b.ne .Lloop_\group\()_\name
	ret
.Lend_\group\()_\name:
	.size ub_\group\()_\name, .-ub_\group\()_\name
.endm

/*
 * Calibration: 64 dependent register ADDs, one cycle each.
 */
.macro cal_body
.rept 64
	add x3, x3, x2
.endr
.endm
KERNEL calibrate, add_chain, 64, UB_CAL, cal_body

/*
 * Fusion. A pair that fuses is one micro-op when its halves are adjacent
 * and two when something stands between them. Each unit is the pair and
 * four independent ADDs, on eight registers used in turn so that no chain
 * is the limit: the loop is bound by what the core renames or executes in
 * a cycle, and a micro-op saved shows as time saved. The variants hold the
 * same six instructions in another order:
 *
 *   adjacent   add, add, add, add, first, second
 *   split      add, add, add, first, add, second
 *
 * A ratio of split to adjacent above 1 says the pair fuses. Branches are
 * never taken and go to the next instruction.
 */
.macro fz_cmp_bcc_a
	cmp x10, x11
.endm
.macro fz_cmp_bcc_b
	b.ne 1f
1:
.endm
.macro fz_cmpw_bcc_a
	cmp w10, w11
.endm
.macro fz_cmpw_bcc_b
	b.ne 1f
1:
.endm
/* Taken: x10 and x11 are both 0. */
.macro fz_cmp_bcc_taken_a
	cmp x10, x11
.endm
.macro fz_cmp_bcc_taken_b
	b.eq 1f
1:
.endm
/* A compare with a shifted or extended operand, and CCMP, which the
 * optimization guides leave out of the pairs that fuse. */
.macro fz_cmpsh_bcc_a
	cmp x10, x11, lsl #2
.endm
.macro fz_cmpsh_bcc_b
	b.ne 1f
1:
.endm
.macro fz_cmpext_bcc_a
	cmp x10, w11, uxtw
.endm
.macro fz_cmpext_bcc_b
	b.ne 1f
1:
.endm
.macro fz_subs_bcc_a
	subs x16, x10, x11
.endm
.macro fz_subs_bcc_b
	b.ne 1f
1:
.endm
.macro fz_cmn_bcc_a
	cmn x10, x11
.endm
.macro fz_cmn_bcc_b
	b.ne 1f
1:
.endm
.macro fz_tst_bcc_a
	tst x10, #1
.endm
.macro fz_tst_bcc_b
	b.ne 1f
1:
.endm
.macro fz_cmpi_bcc_a
	cmp x10, #5
.endm
.macro fz_cmpi_bcc_b
	b.eq 1f
1:
.endm
.macro fz_adds_bcc_a
	adds x16, x10, #1
.endm
.macro fz_adds_bcc_b
	b.eq 1f
1:
.endm
.macro fz_ands_bcc_a
	ands x16, x10, #1
.endm
.macro fz_ands_bcc_b
	b.ne 1f
1:
.endm
.macro fz_add_cbz_a
	add x16, x10, #1
.endm
.macro fz_add_cbz_b
	cbz x16, 1f
1:
.endm
.macro fz_and_cbnz_a
	and x16, x10, #1
.endm
.macro fz_and_cbnz_b
	cbnz x16, 1f
1:
.endm
.macro fz_cmp_csel_a
	cmp x10, x11
.endm
.macro fz_cmp_csel_b
	csel x16, x10, x11, eq
.endm
.macro fz_cmp_cset_a
	cmp x10, x11
.endm
.macro fz_cmp_cset_b
	cset w16, eq
.endm
.macro fz_cmp_csinc_a
	cmp x10, x11
.endm
.macro fz_cmp_csinc_b
	csinc x16, x10, x11, eq
.endm
.macro fz_cmpw_cselw_a
	cmp w10, w11
.endm
.macro fz_cmpw_cselw_b
	csel w16, w10, w11, eq
.endm
.macro fz_cmpi_csel_a
	cmp x10, #5
.endm
.macro fz_cmpi_csel_b
	csel x16, x10, x11, eq
.endm
.macro fz_cmpw_csetw_a
	cmp w10, w11
.endm
.macro fz_cmpw_csetw_b
	cset w16, eq
.endm
.macro fz_and_tbz_a
	and x16, x10, #1
.endm
.macro fz_and_tbz_b
	tbnz x16, #0, 1f
1:
.endm
.macro fz_adrp_add_a
	adrp x16, .
.endm
.macro fz_adrp_add_b
	add x16, x16, #0x123
.endm
.macro fz_movz_movk_a
	mov x16, #0x1234
.endm
.macro fz_movz_movk_b
	movk x16, #0x5678, lsl #16
.endm
.macro fz_movz_movk32_a
	mov w16, #0x1234
.endm
.macro fz_movz_movk32_b
	movk w16, #0x5678, lsl #16
.endm

.macro fz_unit pair, split, r0, r1, r2, r3
	add \r0, \r0, #1
	add \r1, \r1, #1
	add \r2, \r2, #1
.if \split
	fz_\pair\()_a
	add \r3, \r3, #1
	fz_\pair\()_b
.else
	add \r3, \r3, #1
	fz_\pair\()_a
	fz_\pair\()_b
.endif
.endm
.macro fz_body pair, split
.rept 8
	fz_unit \pair, \split, x4, x5, x6, x7
	fz_unit \pair, \split, x12, x13, x14, x15
.endr
.endm
.macro FUSE pair
KERNEL fuse_\pair, adjacent, 16, 0, fz_body, \pair, 0
KERNEL fuse_\pair, split, 16, 0, fz_body, \pair, 1
.endm
FUSE cmp_bcc
FUSE cmpi_bcc
FUSE cmn_bcc
FUSE cmpw_bcc
FUSE cmp_bcc_taken
FUSE cmpsh_bcc
FUSE cmpext_bcc
FUSE subs_bcc
FUSE tst_bcc
FUSE adds_bcc
FUSE ands_bcc
FUSE add_cbz
FUSE and_cbnz
FUSE and_tbz
FUSE cmp_csel
FUSE cmp_cset
FUSE cmp_csinc
FUSE cmpw_cselw
FUSE cmpi_csel
FUSE cmpw_csetw
FUSE adrp_add
FUSE movz_movk
FUSE movz_movk32

/*
 * The same pairs with NOPs for the ADDs, which take a rename slot on most
 * cores and no execution port: where the ADDs above crowd the ports the
 * pair itself wants, this is the cleaner reading, and where the core drops
 * NOPs before rename it reads 1 whether or not the pair fuses.
 */
.macro fn_body pair, split
.rept 16
.if \split
	fz_\pair\()_a
	nop
	fz_\pair\()_b
	nop
.else
	fz_\pair\()_a
	fz_\pair\()_b
	nop
	nop
.endif
.endr
.endm
.macro FUSEN pair
KERNEL fusen_\pair, adjacent, 16, 0, fn_body, \pair, 0
KERNEL fusen_\pair, split, 16, 0, fn_body, \pair, 1
.endm
FUSEN cmp_bcc
FUSEN tst_bcc
FUSEN adds_bcc
FUSEN add_cbz
FUSEN cmp_csel
FUSEN cmp_cset
FUSEN cmpw_cselw
FUSEN adrp_add
FUSEN movz_movk

/*
 * A compare and the select or set that reads it, as a chain through x4:
 * where the fused pair is one operation of one cycle, the split one is
 * two.
 */
.macro fl_csel split
.rept 16
	cmp x4, x10
.if \split
	add x6, x6, #1
	csel x4, x4, x11, eq
.else
	csel x4, x4, x11, eq
	add x6, x6, #1
.endif
.endr
.endm
.macro fl_cset split
.rept 16
	cmp x4, x3
.if \split
	add x6, x6, #1
	cset x4, eq
.else
	cset x4, eq
	add x6, x6, #1
.endif
.endr
.endm
KERNEL fuselat_cmp_csel, adjacent, 16, 0, fl_csel, 0
KERNEL fuselat_cmp_csel, split, 16, 0, fl_csel, 1
KERNEL fuselat_cmp_cset, adjacent, 16, 0, fl_cset, 0
KERNEL fuselat_cmp_cset, split, 16, 0, fl_cset, 1

/*
 * AESE and AESMC on one register fuse on most cores. The pair is a chain
 * through v16, so fusion shows as latency: the split variant has an
 * unrelated ADD between the halves.
 */
.macro aes_body split
.rept 16
	aese v16.16b, v17.16b
.if \split
	add x4, x4, #1
	aesmc v16.16b, v16.16b
.else
	aesmc v16.16b, v16.16b
	add x4, x4, #1
.endif
.endr
.endm
KERNEL fuse_aese_aesmc, adjacent, 16, UB_AES, aes_body, 0
KERNEL fuse_aese_aesmc, split, 16, UB_AES, aes_body, 1

/*
 * A shifted index in an address. The loaded value is 0 and is the next
 * load's index, so each kernel is the load-to-load latency of its form.
 * LLVM's addr-lsl-slow-14 says shifts of 1 and 4 cost a cycle on the
 * Cortex-A57 through A78 and the Neoverse N1 and V1.
 */
.macro al_x_lsl0
.rept 16
	ldr x4, [x1, x4]
.endr
.endm
.macro al_x_lsl3
.rept 16
	ldr x4, [x1, x4, lsl #3]
.endr
.endm
.macro al_w_lsl0
.rept 16
	ldr w4, [x1, x4]
.endr
.endm
.macro al_w_lsl2
.rept 16
	ldr w4, [x1, x4, lsl #2]
.endr
.endm
.macro al_w_uxtw2
.rept 16
	ldr w4, [x1, w4, uxtw #2]
.endr
.endm
.macro al_w_sxtw2
.rept 16
	ldr w4, [x1, w4, sxtw #2]
.endr
.endm
.macro al_h_lsl0
.rept 16
	ldrh w4, [x1, x4]
.endr
.endm
.macro al_h_lsl1
.rept 16
	ldrh w4, [x1, x4, lsl #1]
.endr
.endm
.macro al_h_split
.rept 16
	lsl x5, x4, #1
	ldrh w4, [x1, x5]
.endr
.endm
KERNEL addr_lsl, x_lsl0, 16, 0, al_x_lsl0
KERNEL addr_lsl, x_lsl3, 16, 0, al_x_lsl3
KERNEL addr_lsl, w_lsl0, 16, 0, al_w_lsl0
KERNEL addr_lsl, w_lsl2, 16, 0, al_w_lsl2
KERNEL addr_lsl, w_uxtw2, 16, 0, al_w_uxtw2
KERNEL addr_lsl, w_sxtw2, 16, 0, al_w_sxtw2
KERNEL addr_lsl, h_lsl0, 16, 0, al_h_lsl0
KERNEL addr_lsl, h_lsl1, 16, 0, al_h_lsl1
KERNEL addr_lsl, h_split, 16, 0, al_h_split

/* The same for a 16-byte load, whose shift is 4. The chain returns through
 * FMOV, which every variant pays. */
.macro aq_lsl0
.rept 16
	ldr q24, [x1, x4]
	fmov x4, d24
.endr
.endm
.macro aq_lsl4
.rept 16
	ldr q24, [x1, x4, lsl #4]
	fmov x4, d24
.endr
.endm
.macro aq_split
.rept 16
	lsl x5, x4, #4
	ldr q24, [x1, x5]
	fmov x4, d24
.endr
.endm
KERNEL addr_lsl_q, q_lsl0, 16, 0, aq_lsl0
KERNEL addr_lsl_q, q_lsl4, 16, 0, aq_lsl4
KERNEL addr_lsl_q, q_split, 16, 0, aq_split

/*
 * A shifted or extended operand of ADD: a chain through the operand that
 * is shifted. LLVM's alu-lsl-fast says a shift of up to 4 is free.
 */
.macro as_reg
.rept 32
	add x4, x10, x4
.endr
.endm
.macro as_lsl n
.rept 32
	add x4, x10, x4, lsl #\n
.endr
.endm
.macro as_asr3
.rept 32
	add x4, x10, x4, asr #3
.endr
.endm
.macro as_uxtw n
.rept 32
	add x4, x10, w4, uxtw #\n
.endr
.endm
.macro as_sxtw n
.rept 32
	add x4, x10, w4, sxtw #\n
.endr
.endm
.macro as_split n
.rept 32
	lsl x5, x4, #\n
	add x4, x10, x5
.endr
.endm
KERNEL alu_lsl, reg, 32, 0, as_reg
KERNEL alu_lsl, lsl1, 32, 0, as_lsl, 1
KERNEL alu_lsl, lsl2, 32, 0, as_lsl, 2
KERNEL alu_lsl, lsl3, 32, 0, as_lsl, 3
KERNEL alu_lsl, lsl4, 32, 0, as_lsl, 4
KERNEL alu_lsl, lsl5, 32, 0, as_lsl, 5
KERNEL alu_lsl, lsl12, 32, 0, as_lsl, 12
KERNEL alu_lsl, asr3, 32, 0, as_asr3
KERNEL alu_lsl, uxtw0, 32, 0, as_uxtw, 0
KERNEL alu_lsl, uxtw2, 32, 0, as_uxtw, 2
KERNEL alu_lsl, sxtw2, 32, 0, as_sxtw, 2
KERNEL alu_lsl, split5, 32, 0, as_split, 5

/*
 * A select against a branch that is always predicted. The select waits
 * for its compare; the branch does not. x4 counts up by one a unit either
 * way.
 */
.macro sel_branch
.rept 16
	cmp x4, x10
	b.lo 1f
	add x4, x4, #1
1:
.endr
.endm
.macro sel_csel
.rept 16
	add x5, x4, #1
	cmp x4, x10
	csel x4, x4, x5, lo
.endr
.endm
.macro sel_csinc
.rept 16
	cmp x4, x10
	csinc x4, x4, x4, lo
.endr
.endm
KERNEL select, branch, 16, 0, sel_branch
KERNEL select, csel, 16, 0, sel_csel
KERNEL select, csinc, 16, 0, sel_csinc

/*
 * Pairs against two single accesses: throughput, then a store-to-load
 * round trip in which each loaded value is the next store's data. Apple's
 * cores are reported not to forward to or from a pair.
 */
.macro pl_ldr2
.rept 16
	ldr x4, [x1]
	ldr x5, [x1, #8]
.endr
.endm
.macro pl_ldp off
.rept 16
	ldp x4, x5, [x1, #\off]
.endr
.endm
KERNEL pair_load, ldr2, 16, 0, pl_ldr2
KERNEL pair_load, ldp, 16, 0, pl_ldp, 0
KERNEL pair_load, ldp_off8, 16, 0, pl_ldp, 8

.macro ps_str2
.rept 16
	str x4, [x1]
	str x5, [x1, #8]
.endr
.endm
.macro ps_stp off
.rept 16
	stp x4, x5, [x1, #\off]
.endr
.endm
KERNEL pair_store, str2, 16, 0, ps_str2
KERNEL pair_store, stp, 16, 0, ps_stp, 0
KERNEL pair_store, stp_off8, 16, 0, ps_stp, 8

.macro plq_ldr2
.rept 16
	ldr q24, [x1]
	ldr q25, [x1, #16]
.endr
.endm
.macro plq_ldp off
.rept 16
	ldp q24, q25, [x1, #\off]
.endr
.endm
KERNEL pair_load_q, ldr2, 16, 0, plq_ldr2
KERNEL pair_load_q, ldp, 16, 0, plq_ldp, 0
KERNEL pair_load_q, ldp_off16, 16, 0, plq_ldp, 16

.macro psq_str2
.rept 16
	str q24, [x1]
	str q25, [x1, #16]
.endr
.endm
.macro psq_stp off
.rept 16
	stp q24, q25, [x1, #\off]
.endr
.endm
KERNEL pair_store_q, str2, 16, 0, psq_str2
KERNEL pair_store_q, stp, 16, 0, psq_stp, 0
KERNEL pair_store_q, stp_off16, 16, 0, psq_stp, 16

.macro pf_body sp, lp
.rept 8
.if \sp
	stp x4, x5, [x1]
.else
	str x4, [x1]
	str x5, [x1, #8]
.endif
.if \lp
	ldp x4, x5, [x1]
.else
	ldr x4, [x1]
	ldr x5, [x1, #8]
.endif
.endr
.endm
KERNEL pair_fwd, str2_ldr2, 8, 0, pf_body, 0, 0
KERNEL pair_fwd, stp_ldr2, 8, 0, pf_body, 1, 0
KERNEL pair_fwd, str2_ldp, 8, 0, pf_body, 0, 1
KERNEL pair_fwd, stp_ldp, 8, 0, pf_body, 1, 1

.macro pfq_body sp, lp
.rept 8
.if \sp
	stp q24, q25, [x1]
.else
	str q24, [x1]
	str q25, [x1, #16]
.endif
.if \lp
	ldp q24, q25, [x1]
.else
	ldr q24, [x1]
	ldr q25, [x1, #16]
.endif
.endr
.endm
KERNEL pair_fwd_q, str2_ldr2, 8, 0, pfq_body, 0, 0
KERNEL pair_fwd_q, stp_ldr2, 8, 0, pfq_body, 1, 0
KERNEL pair_fwd_q, str2_ldp, 8, 0, pfq_body, 0, 1
KERNEL pair_fwd_q, stp_ldp, 8, 0, pfq_body, 1, 1

/*
 * A pair store by where it lands in a 16-byte granule: a core that splits
 * a 16-byte store at the granule pays for the pair at 8 what it would not
 * for two single stores there.
 */
.macro pa_stp off
.rept 16
	stp x4, x5, [x1, #\off]
.endr
.endm
.macro pa_str2 off
.rept 16
	str x4, [x1, #\off]
	str x5, [x1, #\off + 8]
.endr
.endm
.macro pa_ldp off
.rept 16
	ldp x4, x5, [x1, #\off]
.endr
.endm
.macro pa_ldr2 off
.rept 16
	ldr x4, [x1, #\off]
	ldr x5, [x1, #\off + 8]
.endr
.endm
KERNEL pair_align_store, stp_16, 16, 0, pa_stp, 16
KERNEL pair_align_store, stp_8, 16, 0, pa_stp, 8
KERNEL pair_align_store, stp_24, 16, 0, pa_stp, 24
KERNEL pair_align_store, str2_16, 16, 0, pa_str2, 16
KERNEL pair_align_store, str2_8, 16, 0, pa_str2, 8
KERNEL pair_align_load, ldp_16, 16, 0, pa_ldp, 16
KERNEL pair_align_load, ldp_8, 16, 0, pa_ldp, 8
KERNEL pair_align_load, ldr2_16, 16, 0, pa_ldr2, 16
KERNEL pair_align_load, ldr2_8, 16, 0, pa_ldr2, 8

/*
 * Register moves: a chain of two a unit. A move the renamer eliminates
 * has no latency; ADD of 0 is the same move as an operation that is not
 * one.
 */
.macro mv_add0
.rept 16
	add x5, x4, #0
	add x4, x5, #0
.endr
.endm
.macro mv_orr_x
.rept 16
	mov x5, x4
	mov x4, x5
.endr
.endm
.macro mv_orr_w
.rept 16
	mov w5, w4
	mov w4, w5
.endr
.endm
.macro mv_fmov_d
.rept 16
	fmov d25, d24
	fmov d24, d25
.endr
.endm
.macro mv_mov_v
.rept 16
	mov v25.16b, v24.16b
	mov v24.16b, v25.16b
.endr
.endm
KERNEL move, add0, 32, 0, mv_add0
KERNEL move, orr_x, 32, 0, mv_orr_x
KERNEL move, orr_w, 32, 0, mv_orr_w
KERNEL move, fmov_d, 32, 0, mv_fmov_d
KERNEL move, mov_v, 32, 0, mv_mov_v

/*
 * Zeroing. Each unit zeroes a register and adds to it; when the zeroing
 * does not depend on the register's old value the units are independent,
 * and when it does they are a chain of two cycles.
 */
.macro zr_movz
.rept 16
	mov x4, #0
	add x4, x4, #1
.endr
.endm
.macro zr_movz_w
.rept 16
	mov w4, #0
	add x4, x4, #1
.endr
.endm
.macro zr_orr_zr
.rept 16
	mov x4, xzr
	add x4, x4, #1
.endr
.endm
.macro zr_eor_self
.rept 16
	eor x4, x4, x4
	add x4, x4, #1
.endr
.endm
.macro zr_sub_self
.rept 16
	sub x4, x4, x4
	add x4, x4, #1
.endr
.endm
.macro zr_and_zr
.rept 16
	and x4, x4, xzr
	add x4, x4, #1
.endr
.endm
KERNEL zero, movz, 16, 0, zr_movz
KERNEL zero, movz_w, 16, 0, zr_movz_w
KERNEL zero, orr_zr, 16, 0, zr_orr_zr
KERNEL zero, eor_self, 16, 0, zr_eor_self
KERNEL zero, sub_self, 16, 0, zr_sub_self
KERNEL zero, and_zr, 16, 0, zr_and_zr

.macro zv_movi_2d
.rept 16
	movi v24.2d, #0
	add v24.2d, v24.2d, v17.2d
.endr
.endm
.macro zv_movi_d
.rept 16
	movi d24, #0
	add v24.2d, v24.2d, v17.2d
.endr
.endm
.macro zv_movi_16b
.rept 16
	movi v24.16b, #0
	add v24.2d, v24.2d, v17.2d
.endr
.endm
.macro zv_eor_self
.rept 16
	eor v24.16b, v24.16b, v24.16b
	add v24.2d, v24.2d, v17.2d
.endr
.endm
.macro zv_fmov_xzr
.rept 16
	fmov d24, xzr
	add v24.2d, v24.2d, v17.2d
.endr
.endm
.macro zv_fmov_wzr
.rept 16
	fmov s24, wzr
	add v24.2d, v24.2d, v17.2d
.endr
.endm
KERNEL zero_v, movi_2d, 16, 0, zv_movi_2d
KERNEL zero_v, movi_d, 16, 0, zv_movi_d
KERNEL zero_v, movi_16b, 16, 0, zv_movi_16b
KERNEL zero_v, eor_self, 16, 0, zv_eor_self
KERNEL zero_v, fmov_xzr, 16, 0, zv_fmov_xzr
KERNEL zero_v, fmov_wzr, 16, 0, zv_fmov_wzr

/*
 * Store-to-load forwarding by the widths and overlap of the pair: each
 * loaded value is the next store's data.
 */
.macro fw_x_x
.rept 8
	str x4, [x1]
	ldr x4, [x1]
.endr
.endm
.macro fw_w_w
.rept 8
	str w4, [x1]
	ldr w4, [x1]
.endr
.endm
.macro fw_b_b
.rept 8
	strb w4, [x1]
	ldrb w4, [x1]
.endr
.endm
.macro fw_x_b3
.rept 8
	str x4, [x1]
	ldrb w4, [x1, #3]
.endr
.endm
.macro fw_x_w4
.rept 8
	str x4, [x1]
	ldr w4, [x1, #4]
.endr
.endm
.macro fw_b_x
.rept 8
	strb w4, [x1]
	ldr x4, [x1]
.endr
.endm
.macro fw_b3_x
.rept 8
	strb w4, [x1, #3]
	ldr x4, [x1]
.endr
.endm
.macro fw_b_w
.rept 8
	strb w4, [x1]
	ldr w4, [x1]
.endr
.endm
.macro fw_ww_x
.rept 8
	str w4, [x1]
	str w4, [x1, #4]
	ldr x4, [x1]
.endr
.endm
.macro fw_x_x1
.rept 8
	str x4, [x1]
	ldur x4, [x1, #1]
.endr
.endm
.macro fw_q_x8
.rept 8
	str q24, [x1]
	ldr x4, [x1, #8]
	fmov d24, x4
.endr
.endm
.macro fw_xx_q
.rept 8
	stp x4, x4, [x1]
	ldr q24, [x1]
	fmov x4, d24
.endr
.endm
.macro fw_q_q
.rept 8
	str q24, [x1]
	ldr q24, [x1]
.endr
.endm
KERNEL forward, x_x, 8, 0, fw_x_x
KERNEL forward, w_w, 8, 0, fw_w_w
KERNEL forward, b_b, 8, 0, fw_b_b
KERNEL forward, x_b3, 8, 0, fw_x_b3
KERNEL forward, x_w4, 8, 0, fw_x_w4
KERNEL forward, b_x, 8, 0, fw_b_x
KERNEL forward, b3_x, 8, 0, fw_b3_x
KERNEL forward, b_w, 8, 0, fw_b_w
KERNEL forward, ww_x, 8, 0, fw_ww_x
KERNEL forward, x_x1, 8, 0, fw_x_x1
KERNEL forward, q_x8, 8, 0, fw_q_x8
KERNEL forward, xx_q, 8, 0, fw_xx_q
KERNEL forward, q_q, 8, 0, fw_q_q

/*
 * Where an access lands: aligned, misaligned inside a 64-byte line,
 * across a line, across a page. A load-to-load chain through the index,
 * then independent loads and stores.
 */
.macro cx_chain off
	add x12, x1, #\off
.rept 16
	ldr x4, [x12, x4]
.endr
.endm
KERNEL cross_load_lat, aligned, 16, 0, cx_chain, 0
KERNEL cross_load_lat, misaligned, 16, 0, cx_chain, 1
KERNEL cross_load_lat, line, 16, 0, cx_chain, 60
KERNEL cross_load_lat, page, 16, 0, cx_chain, 4092

.macro cx_load off
	add x12, x1, #\off
.rept 4
	ldr x4, [x12]
	ldr x5, [x12]
	ldr x6, [x12]
	ldr x7, [x12]
.endr
.endm
KERNEL cross_load, aligned, 16, 0, cx_load, 0
KERNEL cross_load, misaligned, 16, 0, cx_load, 1
KERNEL cross_load, line, 16, 0, cx_load, 60
KERNEL cross_load, page, 16, 0, cx_load, 4092

.macro cx_store off
	add x12, x1, #\off
.rept 16
	str x10, [x12]
.endr
.endm
KERNEL cross_store, aligned, 16, 0, cx_store, 0
KERNEL cross_store, misaligned, 16, 0, cx_store, 1
KERNEL cross_store, line, 16, 0, cx_store, 60
KERNEL cross_store, page, 16, 0, cx_store, 4092

.macro cx_loadq off
	add x12, x1, #\off
.rept 4
	ldr q24, [x12]
	ldr q25, [x12]
	ldr q26, [x12]
	ldr q27, [x12]
.endr
.endm
KERNEL cross_load_q, aligned, 16, 0, cx_loadq, 0
KERNEL cross_load_q, misaligned, 16, 0, cx_loadq, 8
KERNEL cross_load_q, line, 16, 0, cx_loadq, 56
KERNEL cross_load_q, page, 16, 0, cx_loadq, 4088

.macro cx_storeq off
	add x12, x1, #\off
.rept 16
	str q24, [x12]
.endr
.endm
KERNEL cross_store_q, aligned, 16, 0, cx_storeq, 0
KERNEL cross_store_q, misaligned, 16, 0, cx_storeq, 8
KERNEL cross_store_q, line, 16, 0, cx_storeq, 56
KERNEL cross_store_q, page, 16, 0, cx_storeq, 4088

	.section .note.GNU-stack,"",%progbits
