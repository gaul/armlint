# armlint

armlint examines AArch64 machine code to find suboptimal instruction
sequences. For example, building the constant `0x66666666` as

```asm
movz w0, #0x6666
movk w0, #0x6666, lsl #16
```

is two instructions where one would do, because `0x66666666` is encodable
as an AArch64 logical (bitmask) immediate:

```asm
mov w0, #0x66666666     ; orr w0, wzr, #0x66666666
```

armlint helps compiler writers and assembly authors generate tighter
code, and documents corners of the A64 instruction set.

## Implemented analyses

Each row links to its full description -- mechanics, soundness, and what
the rewrite saves -- in [analyses.md](analyses.md). Candidate checks
not yet implemented live in [TODO.md](TODO.md).

<details>
<summary>All 100+ analyses (click to expand)</summary>

| Pattern | Rewrite |
| --- | --- |
| [`movz`/`movn` + `movk` (over-long constant)](analyses.md#suboptimal-movzmovk-sequence) | what LLVM's `expandMOVImm` builds it with: bitmask-immediate `mov`, minimal `movz`/`movn` + `movk` chain, `orr` + `movk`, two bitmask immediates, or `movn` + `eor`/`eon` |
| [`lsl`/`lsr`/`asr`/`ror` + `add`/`sub`/`and`/`orr`/`eor`/`cmp`/`cmn`/`tst`](analyses.md#shift-foldable-into-shifted-register-form) | `add Rd, Rn, Rm, <shift> #n` / `cmp Rn, Rm, <shift> #n` |
| [`lsl`/`lsr` + shifted `orr`/`eor`/`add` (funnel/rotate)](analyses.md#funnel-shift-foldable-into-extr-or-ror) | `extr Rd, Rhi, Rlo, #lsb` (or `ror` when both halves match) |
| [`sxtw`/`uxtb`/`sxtb`/`mov w, w` + `add`/`sub`/`cmp`/`cmn`](analyses.md#extend-foldable-into-shiftedextended-register-form) | `add Rd, Rn, Wm, sxtw` / `cmp Rn, Wm, uxtw` |
| [`sxtw`/`sxtb`/`uxth` + `orr`/`eor`/`and` whose `lsl` shifts the extension out](analyses.md#extension-discarded-by-logical-op-shift) | the op reads the source, the extension deleted |
| [`cmp`/`cmn`/`tst` zero-test + `b.eq`/`b.ne` (`b.hi`/`b.ls` after `cmp`)](analyses.md#compare-zero-branch-foldable-into-cbzcbnz) | `cbz`/`cbnz` |
| [`cmp`/`cmn`/`tst` zero-test + `b.lt`/`b.ge`/`b.mi`/`b.pl`](analyses.md#compare-zero-signed-branch-foldable-into-tbztbnz) | `tbnz`/`tbz Rn, #(msb)` |
| [`tst #(1<<k)` + `b.eq`/`b.ne`](analyses.md#tst-single-bit--beqne-foldable-into-tbztbnz) | `tbz`/`tbnz Rn, #k` |
| [`mov #1` + `lsl` by a register + `tst` + `b.eq`/`b.ne`](analyses.md#mov-1--lsl--tst--beqne-foldable-to-lsr--tbztbnz) | `lsr` + `tbz`/`tbnz Rd, #0` |
| [`cmp`/`cmn xzr, Rm, <shift> #k` + `b.eq`/`b.ne`](analyses.md#zero-compare-of-a-shifted-register--beqne-replaceable-by-tst) | `tst Rm, #mask` |
| [`tst #(1<<k)` + `cset`/`csetm`](analyses.md#tst-single-bit--csetcsetm-foldable-into-ubfxsbfx) | `ubfx`/`sbfx Rd, Rn, #k, #1` |
| [single-bit `and`/`ubfx`/`lsr #31` + `cbz`/`cbnz`](analyses.md#single-bit-test--cbzcbnz-foldable-into-tbztbnz) | `tbz`/`tbnz Rs, #k` |
| [`neg` + `cbz`/`cbnz` of the result](analyses.md#neg--cbzcbnz-foldable-to-cbzcbnz-of-the-source) | `cbz`/`cbnz` of the source |
| [`cset` + `cbz`/`cbnz`](analyses.md#cset--cbzcbnz-foldable-into-bcond) | `b.<cond>` / `b.<inverse cond>` |
| [`cset` + `eor #1`](analyses.md#cset--cbzcbnz-foldable-into-bcond) | `cset <inverse cond>` |
| [`cset` + `neg`](analyses.md#cset--cbzcbnz-foldable-into-bcond) | `csetm` |
| [`b.cond` over one `mov`/`mov #0`/`#1`/`#-1`/`add #1`/`neg`/`mvn`](analyses.md#bcond-over-one-instruction-foldable-into-a-conditional-select) | `csel`/`csinc`/`csinv Rd, Rd, Rm\|zr, cond`, or `cinc`/`cneg`/`cinv Rd, Rd, <inverse cond>` |
| [`br x30`](analyses.md#br-x30-foldable-to-ret) | `ret` (engages the return-address predictor) |
| [branch to the next instruction](analyses.md#branch-to-the-next-instruction-is-a-no-op) | delete (both outcomes fall through; `bl` excluded) |
| [`b.cond`/`cbz`/`tbz` over a `b L` in the same function](analyses.md#conditional-branch-over-a-b-foldable-to-the-inverted-branch) | the inverted branch to `L` |
| [`lsl` + `lsr`/`asr`](analyses.md#bitfield-op-via-two-shifts-foldable-into-ubfxsbfx-or-ubfizsbfiz) | `ubfx`/`sbfx`/`ubfiz`/`sbfiz` |
| [`lsr`/`asr` + `and #mask`](analyses.md#shift-and-mask-bitfield-extraction-foldable-into-ubfx) | `ubfx` |
| [`and #mask` + `lsr`](analyses.md#mask-and-shift-bitfield-extraction-foldable-into-ubfx) | `ubfx` |
| [`and #mask`/`uxtb`/`uxth`/`uxtw`/`mov`/`sxtb`/`sxth`/`sxtw` + `lsl` (or `lsr` + `lsl`)](analyses.md#mask-and-shift-left-foldable-into-ubfiz-or-shift-round-trip-into-a-clearing-and) | `ubfiz`/`sbfiz` (or clearing `and`) |
| [`and #mask`/`uxtb`/`uxth`/`sxtb`/`sxth`/`sxtw` read only by `strb`/`strh`/`str w` of no more bits](analyses.md#mask-or-extend-read-only-by-narrower-stores) | drop the mask or extend; the stores take its source |
| [zeroing producer + `uxtb`/`uxth`/`uxtw`/`and`/`mov Wd, Wd`, adjacent or not](analyses.md#redundant-zero-extension-after-a-producer-that-already-zeroed-those-bits) | drop the zero-extension |
| [`mov xd, xd`](analyses.md#mov-xd-xd-is-a-literal-no-op) | remove (architectural no-op) |
| [instruction recomputing a value its register or NZCV already holds, across a gap](analyses.md#value-already-in-its-register-local-value-numbering) | delete (an ADR/ADRP of a held page is reported apart: a relink fix) |
| [register write overwritten before any read, across a gap](analyses.md#register-write-overwritten-unread) | delete the write |
| [conditional branch the path to it already decides](analyses.md#conditional-branch-decided-by-known-values) | delete it (never taken) or `b` (always taken) |
| [`csel`/`csinc`/`csinv`/`csneg` whose condition the path decides](analyses.md#conditional-select-decided-by-known-flags) | `mov` of the operand it picks (`add #1`/`mvn`/`neg` of it, or the constant) |
| [ALU operation whose inputs are all known values, or whose result the known bits pin](analyses.md#operation-on-known-values-foldable-to-mov-imm) | `mov Rd, #result`, or delete when Rd already holds it |
| [`and #mask`/`ubfx #0` of a value its known bits already keep inside the mask](analyses.md#andubfx-that-known-bits-make-a-no-op) | delete in place, `mov Rd, Rn` out of place |
| [sign-extending producer + `sxtb`/`sxth`/`sxtw`](analyses.md#redundant-sign-extension-after-a-producer-that-already-replicated-the-sign) | drop the sign-extension |
| [`and`/`uxt*`/`sxt*`/`mov Wd, Wm` + a narrower `and`/`ands`/`tst`/`uxt*`/`sxt*`](analyses.md#andextend-chain-foldable-to-one) | the second reading the first's source, or one `and` of the intersected masks |
| [`asr`/`lsl`/`sbfx`/`sbfiz` W + `sxtw` of the result](analyses.md#w-form-shift--sxtw-foldable-into-sbfxsbfiz) | `sbfx`/`sbfiz Xd, Xn` of the same field |
| [`and`/`orr`/`eor`/`sub`/`bic`/`orn`/`eon` with `Rs, Rs`](analyses.md#self-op-identities-andorreorsubbicorneon-rd-rs-rs) | `mov` / zero / all-ones |
| [`ldr`+`ldr` / `str`+`str` (consecutive)](analyses.md#adjacent-ldrstr-foldable-into-ldpstp) | `ldp`/`stp` (integer or FP/SIMD, and `ldpsw`); notes where a slot is in flight, since Apple cores do not forward a store to a pair load or a pair store to a load |
| [`ldr`+`ldr` / `str`+`str` each moving the base by its width (a pop or push)](analyses.md#adjacent-writeback-ldrstr-foldable-into-a-writeback-ldpstp) | `ldp`/`stp` with the same writeback (integer or FP/SIMD, and `ldpsw`) |
| [`str wzr`+`str wzr` (consecutive zero stores)](analyses.md#adjacent-zero-stores-foldable-into-str-xzr) | `str`/`stur xzr` |
| [`stp wzr, wzr` (W-form)](analyses.md#stp-wzr-wzr-foldable-into-str-xzr) | `str`/`stur xzr` |
| [`movi #0` + vector `cmeq`/`cmge`/`cmgt` (or FP `fcm*`)](analyses.md#zeroing-movi-then-vector-compare-foldable-to-compare-with-zero) | `cmeq`/`cmge`/`cmgt`/`cmle`/`cmlt Vd, X, #0` (drop the `movi`) |
| [`and` + `and`/`ubfiz` + `orr` (clear/isolate/merge)](analyses.md#bfxil-and-bfi-bitfield-insert-synthesis) | `bfxil`/`bfi` |
| [`and #lowmask` + `orr Rm, lsl #k` (or high mask + `lsr`; field reaches the top)](analyses.md#bfi-and-bfxil-synthesis-from-and--shifted-orr) | `bfi`/`bfxil` |
| [`csel Rd, Rn, Rn, cond`](analyses.md#csel-same-operand-identity-csel-rd-rn-rn-cond) | `mov Rd, Rn` |
| [`fcsel Vd, Vn, Vn, cond`](analyses.md#fcsel-same-operand-identity-fcsel-vd-vn-vn-cond) | `fmov Vd, Vn` |
| [`add`/`sub Rd, Rn, #0`](analyses.md#addsub-0-is-redundant) | `mov Rd, Rn`, or remove |
| [`add`/`sub #a` + `add`/`sub #b` (same register)](analyses.md#addsub-immediate-chain-foldable-to-one) | one `add`/`sub` carrying the sum (or `mov`) |
| [`adds`/`subs`/`ands` + `cmp #0` + `b.eq`/`b.ne`](analyses.md#redundant-zero-cmptst-after-a-flag-setting-alu) | drop the redundant `cmp`/`tst` |
| [`add`/`sub`/`and`/`bic` + `cmp #0` + `b.eq`/`b.ne`](analyses.md#addsubandbic--zero-cmp-foldable-to-s-variant) | `adds`/`subs`/`ands`/`bics` (drop the `cmp`/`tst`) |
| [`sub` + `cmp` / `add` + `cmn` of the same operands (either order)](analyses.md#sub--cmp-of-identical-operands-foldable-to-subs) | `subs`/`adds` (flag-exact; drop the compare) |
| [`add` + `cmp` of the sum with an operand, read by `lo`/`hs` (or `hi`/`ls`)](analyses.md#add--cmp-of-the-sum-with-an-operand-foldable-to-adds) | `adds`, readers on `hs`/`lo` (the carry) |
| [`subs`/`adds` + `cmp`/`cmn` of its own operands](analyses.md#subsadds--cmpcmn-of-identical-operands-redundant-compare) | drop the compare (flags already set) |
| [`cmp`/`cmn`/`tst`/`ccmp` whose flags are overwritten unread](analyses.md#compare-whose-flags-are-overwritten-unread) | delete (the compare writes no register) |
| [`cmp #0` + `cset`/`csetm` of `lt`/`mi`](analyses.md#compare-zero-sign-csetcsetm-foldable-into-lsrasr) | `lsr`/`asr Rd, Rn, #(msb)` (the sign bit; drop the compare) |
| [`cmp #0`/`tst`/`cmn #1` + `csel`/`csinv` clamping at 0 or -1](analyses.md#compare-with-0-or--1--cselcsinv-clamp-foldable-to-a-logical-op-of-the-sign) | `bic`/`and`/`orr`/`orn Rd, Rn, Rn, asr #(msb)` |
| [`cmp x, m` + `csel t, m, zr` + `sub d, x, t`](analyses.md#cmp--csel-of-the-subtrahend-or-zero--sub-foldable-to-subs--csel) | `subs t, x, m` + `csel d, t, x` |
| [`cmp x, #0` + `cset t, ne` + `sub d, x, t` (saturating decrement)](analyses.md#cmp-0--cset-ne--sub-foldable-to-subs-1--cinc-saturating-decrement) | `subs d, x, #1` + `cinc d, d, lo` |
| [`mov #2^N` + `mul`](analyses.md#mul-by-constant-foldable-to-shiftadd) | `lsl`, or `add Rd, Ra, Ra, lsl #N` |
| [`mov #C` + `mneg`](analyses.md#mneg-by-constant-foldable-to-negsub) | `neg`, or shifted `neg`/`sub` |
| [`mov #2^N` + `madd`/`msub`](analyses.md#mov--maddmsub-foldable-to-shifted-addsub) | `add`/`sub Rd, Ra, Rn, lsl #N` |
| [`mov #2^N` + `udiv`](analyses.md#udiv-by-constant-foldable-to-shift) | `lsr` |
| [`mov #2^N` + `udiv` + `msub` (remainder)](analyses.md#remainder-by-power-of-two-foldable-to-and) | `and Rd, Rn, #(2^N-1)` |
| [`mov #C` + `add`/`sub`](analyses.md#mov--addsub-foldable-to-immediate-form) | `add`/`sub Rd, Rn, #C` (sign-crossed `add`↔`sub`, `cmp`↔`cmn` for `#-C`) |
| [`movz`/`movn` + `movk` of a constant below 2^24 + `add`/`sub`](analyses.md#mov--addsub-foldable-to-two-immediate-addsubs) | `add`/`sub Rd, Rn, #hi, lsl #12` + `add`/`sub Rd, Rd, #lo` (`add`↔`sub` for a negative constant) |
| [`mov #0x80000000` + `add`/`sub` (the sign bit)](analyses.md#mov--addsub-of-the-sign-bit-foldable-to-eor) | `eor Rd, Rn, #0x80000000`: adding the sign bit flips it |
| [`mov #C` + `and`/`orr`/`eor`/`ands` or `bic`/`orn`/`eon`/`bics`](analyses.md#mov--andorreorands-or-bicorneonbics-foldable-to-bitmask-immediate) | `and`/`orr`/`eor`/`ands Rd, Rn, #C` (`#~C` for the inverting forms) |
| [the same with C two logical immediates](analyses.md#mov--andorreorands-or-bicorneonbics-foldable-to-two-logical-immediates) | `and Rd, Rn, #A` + `and Rd, Rd, #B` (`orr`/`eor` of two disjoint runs) |
| [`mov #INT_MIN` or `#INT_MAX` + `cmp` + `b.eq`/`b.ne`](analyses.md#mov--cmp--beqne-against-int_minint_max-foldable-to-bvsbvc) | `cmp xzr, Xn` or `cmn Xn, #1` + `b.vs`/`b.vc` |
| [`mov #C` + `ccmp`/`ccmn`](analyses.md#mov--ccmpccmn-foldable-to-immediate-form) | `ccmp`/`ccmn Rn, #C, #nzcv, cond` (sign-crossed for `#-C`) |
| [`cmp`/`cmn` + `ccmp`/`ccmn` on one register + `b.cond`/`csel`, one compare deciding it](analyses.md#cmp--ccmp-chain-decidable-by-one-compare) | that `cmp`/`cmn` (or `cbz`/`cbnz`) with the reader's condition adjusted |
| [`b.cond` + `cmp`/`cmn` + `b.cond`, sharing a target or the first skipping the pair](analyses.md#bcond--cmp--bcond-foldable-into-ccmp--bcond) | `ccmp`/`ccmn Rn, op, #nzcv, <inverse cond>` in the first branch's slot (one instruction and one branch fewer per link) |
| [`mov #(2^32-k)` + `cmp Xn` of a zero-extended value, read only through Z and C](analyses.md#mov--cmp-of-a-32-bit-value-against-232-k-foldable-to-w-form-cmn) | `cmn Wn, #k` |
| [`mov #1` + `csel`](analyses.md#mov-1--csel-foldable-to-csinccset) | `csinc Rd, Rn, wzr, cc` (`cset` when the other operand is ZR) |
| [`mov #-1` + `csel`](analyses.md#mov-1--csel-foldable-to-csinccset) | `csinv Rd, Rn, wzr, cc` (`csetm` when the other operand is ZR) |
| [`mov` + `mov` + `csel` of constants one apart, complementary or negated](analyses.md#mov--csel-of-two-constants-foldable-to-csinccsinvcsneg) | one `mov` + `csinc`/`csinv`/`csneg Rd, Rn, Rn, cc` |
| [`mov #C` + `lsl`/`lsr`/`asr`/`ror` (register amount)](analyses.md#mov--variable-shift-foldable-to-immediate-shift) | immediate-form shift, amount `C mod 32`/`64` |
| [`mov #32`/`#64`/`#31`/`#63` + `sub` read only as a shift amount](analyses.md#mov--sub-of-a-shift-amount-foldable-to-negmvn) | `neg`/`mvn` of the subtrahend |
| [`mov #bits`/`#C` + `fmov`/`scvtf`/`ucvtf` from GPR](analyses.md#mov--fmovscvtfucvtf-foldable-to-fmov-immediate) | `fmov Sd`/`Dd, #imm` |
| [`fmov`/`scvtf`/`dup` of `wzr`/`xzr` (or `mov #0` + transfer)](analyses.md#fpvector-zeroing-via-gpr-foldable-to-movi) | `movi dN, #0` / `movi vN.T, #0` |
| [`sxtw`/`mov w, w` + `scvtf`/`ucvtf Xn`](analyses.md#widening-extend--scvtfucvtf-foldable-to-w-form-conversion) | `scvtf`/`ucvtf` of `Wn` |
| [`ldr w8` + `scvtf`/`ucvtf` from GPR](analyses.md#load--scvtfucvtf-via-gpr-foldable-to-fp-load--convert) | `ldr s0` + FP-side convert (no cross-file transfer) |
| [`ldr`/`ldrsw` (literal) of an encodable constant](analyses.md#ldr-literal-foldable-to-movfmov-immediate) | `mov #imm` / `fmov #imm8` / `movi`+`mvni` for Q (no memory access) |
| [`adr` + `ldr [x8]`/`br x16`](analyses.md#adr--single-use-of-its-target-foldable-to-the-direct-form) | `ldr Rt, <literal>` / `b L` |
| [`umov Wd, Vn.s[0]` / `Xd, Vn.d[0]`](analyses.md#umov-of-lane-0-foldable-to-fmov) | `fmov Wd, Sn` / `Xd, Dn` (cheaper port; `.h[0]` under `-m fp16`) |
| [`umov`/`mov` of a lane, or `fmov w`/`x` from FP, + `sxtb`/`sxth`/`sxtw` of it](analyses.md#lane-move--sign-extension-foldable-to-smov) | `smov` of the lane |
| [vector `mvn` + `and`/`orr` of the complement](analyses.md#vector-mvn--andorr-foldable-to-bicorn) | `bic`/`orn` |
| [vector `ushr`/`sshr`/`urshr`/`srshr` + `add` onto the sum's register](analyses.md#vector-shift-right--add-foldable-to-shift-right-accumulate) | `usra`/`ssra`/`ursra`/`srsra` |
| [vector `ushll`/`sshll` (or `uxtl`/`sxtl`) + `shl` of the result](analyses.md#vector-ushllsshll--shl-foldable-to-one-widening-shift) | `ushll`/`sshll` by the sum, or `shll` |
| [`and Xd, Xn, #0xffffffff` / `ubfx Xd, Xn, #0, #32`](analyses.md#low-32-zero-extension-foldable-to-mov-wd-wn) | `mov Wd, Wn` (a rename on Neoverse rather than an ALU op) |
| [`cmp` + `csel` (max/min shape, incl. against a constant a register holds)](analyses.md#cssc-synthesis-feature-gated--m-cssc) | `smax`/`smin`/`umax`/`umin`, register or `#imm` (`-m cssc`) |
| [`cmp #0` + `cneg`](analyses.md#cssc-synthesis-feature-gated--m-cssc) | `abs` (`-m cssc`) |
| [`rbit` + `clz`](analyses.md#cssc-synthesis-feature-gated--m-cssc) | `ctz` (`-m cssc`) |
| [NEON popcount round trip](analyses.md#cssc-synthesis-feature-gated--m-cssc) | `cnt Xd, Xn` (`-m cssc`) |
| [`cmp` + `b.<cond>`](analyses.md#compare-and-branch-synthesis-feature-gated--m-cmpbr) | `cb<cond> Rn, Rm`/`#imm, label` (`-m cmpbr`) |
| [`eor` + `eor` (16B vectors)](analyses.md#three-operand-sha3-logic-synthesis-feature-gated--m-sha3) | `eor3 Vd, Vn, Vm, Va` (`-m sha3`) |
| [`bic` + `eor` (16B vectors)](analyses.md#three-operand-sha3-logic-synthesis-feature-gated--m-sha3) | `bcax Vd, Vn, Vm, Va` (`-m sha3`) |
| [`autiasp`/`autibsp` + `ret`](analyses.md#split-pointer-authentication-return-foldable-into-retaaretab-feature-gated--m-pauth) | `retaa`/`retab` (`-m pauth`; auto-armed on arm64e) |
| [unsigned LR spill; raw `br`/`blr`; zero-discriminator `braaz`/`blraaz`](analyses.md#pac-hygiene-audit--a-pac-auto-armed-on-arm64e) | audit-only review items (`-a pac`; auto-armed on arm64e) |
| [`mov` chain + `cmp`/`tst`/`ccmp`/`ldr` whose immediate form the value misses](analyses.md#immediate-misfit-audit--a-imm) | audit-only review items, tallied by value, the constants within one step of an immediate first (`-a imm`) |
| [`mov` chain + `cmp`/`tst`/`ccmp`/`ldr` whose immediate form the value fits, the register not proven dead](analyses.md#constant-audit--a-const) | audit-only review items, every site tallied by value (`-a const`) |
| [`cmp`/`cmn`/`tst` kept from its `b.cond`, or a 32-bit `cmp` from its `csel`/`cset`, by instructions that depend on neither: `cmp x0, x1 ; mov x9, x3 ; b.lt`](analyses.md#compare-split-from-its-conditional-branch-or-select--a-fusion) | audit-only review items: the pair fuses only when adjacent (`-a fusion`) |
| [callee-saved registers saved, then a branch to a return that uses none of them: `stp x19, x20, [sp, #16] ; cbz x0, exit`](analyses.md#callee-saved-registers-saved-on-a-path-that-uses-none--a-shrinkwrap) | audit-only review items: shrink-wrapping would move the saves past the branch (`-a shrinkwrap`) |
| [`stp` of X registers through SP at 8 modulo 16: `stp x19, x20, [sp, #8]`](analyses.md#stp-across-a-16-byte-boundary-of-the-stack--a-align) | audit-only review items: the pair lies across a 16-byte boundary, slower than two `str` on a core that splits it (`-a align`) |
| [a load, store or store-exclusive whose register fields overlap: `ldr x0, [x0], #8`, `ldp x1, x1, [sp]`, `stxr w0, x0, [x1]`](analyses.md#unpredictable-register-overlap--a-correctness) | audit-only review items: the encoding is UNPREDICTABLE, and cores differ on it (`-a correctness`) |
| [`movprfx` + an instruction it cannot prefix: another destination, the destination as a source too, another predicate or element size](analyses.md#movprfx-before-an-instruction-it-cannot-prefix--a-correctness) | audit-only review items: the pair is UNPREDICTABLE (`-a correctness`) |
| [a call, then a read of what it does not preserve: the flags (`bl f ; b.eq`), or after `blr` a scratch register or the upper half of `v8`-`v15`](analyses.md#read-of-what-a-call-left-undefined--a-correctness) | audit-only review items: the value read is whatever the callee left (`-a correctness`; the registers also need `-m aapcs64`) |
| [a load-exclusive and store-exclusive that break the pairing rules: a memory access or call between them (`ldxr x1, [x0] ; str x1, [sp] ; stxr w2, x1, [x0]`), another size or address, or no load at all](analyses.md#exclusive-pair-broken-or-mismatched--a-correctness) | audit-only review items: the loop may never make progress, or the store is not exclusive (`-a correctness`) |
| [a return that leaves the frame wrong: sp not where the function found it, a saved callee-saved register (x19-x29, d8-d15) not restored, a signed return address not authenticated or authenticated at another sp; and sp moved off 16-byte alignment (`sub sp, sp, #8`)](analyses.md#frame-not-as-the-caller-left-it--a-correctness) | audit-only review items: a path skips part of the epilogue, or the epilogue does not match the prologue (`-a correctness`; the sp and register findings also need `-m aapcs64`) |
| [unwind information that disagrees with the code at a call: the CFA, the slot `x30` or a callee-saved register was saved in, or whether `x30` is signed](analyses.md#unwind-information-that-does-not-match-the-code--a-correctness) | audit-only review items: exceptions, backtraces and profilers go wrong in a function that runs correctly (`-a correctness`, linked ELF with `.eh_frame`) |
| [`ldxr`/`stxr` fetch-op retry loop](analyses.md#exclusive-monitor-retry-loop-foldable-into-an-lse-atomic-feature-gated--m-lse) | `ldadd`/`ldset`/`ldeor`/`ldclr` (+ `mvn`/`neg`/`mov` pre-op) (`-m lse`) |
| [`ldxr`/`stxr` exchange retry loop](analyses.md#exclusive-monitor-retry-loop-foldable-into-an-lse-atomic-feature-gated--m-lse) | `swp` (`-m lse`) |
| [`ldxr` + `cmp` + `b.ne` + `stxr` CAS retry loop](analyses.md#exclusive-monitor-retry-loop-foldable-into-an-lse-atomic-feature-gated--m-lse) | `mov` + `cas` + `cmp` (`-m lse`) |
| [`mov #C` + `orr Xd, x28, Xc` (V8 cage base)](analyses.md#mov--cage-base-orr-foldable-to-add-immediate-feature-gated--m-v8) | `add Xd, x28, #C` (`-m v8`) |
| [`movprfx z0, z0`, `movprfx z0.s, p1/m, z0.s`](analyses.md#movprfx-of-a-register-onto-itself) | deleted: the prefix copies a register onto itself |
| [`ands`/`brkas`/`cmpeq`/`pfirst`/`ptrues` ... + `ptest` of its result under the same predicate](analyses.md#redundant-ptest-after-a-flag-setting-predicate-operation) | `ptest` deleted: NZCV already holds the test |
| [`and`/`orr`/`brka`/`brkpa`/`rdffr`/`ptrue` ... + `ptest` of its result under the same predicate](analyses.md#predicate-operation--ptest-foldable-to-the-flag-setting-form) | the flag-setting form: `ands`, `orrs`, `brkas`, `brkpas`, `rdffrs`, `ptrues` |
| [`mov x16, #20` + `rdvl x17, #1` + `mul`/`madd`](analyses.md#mov--rdvl--mulmadd-foldable-to-rdvladdvl) | `rdvl x16, #20` / `addvl x16, x1, #20`; two of them, or `rdvl` + a shift, for a larger multiple |
| [`fmul` + in-place `fneg`](analyses.md#fmul--fneg-foldable-to-fnmul) | `fnmul` (bit-exact in every rounding mode) |
| [`fsub` + `fabs` of the difference](analyses.md#fsub--fabs-foldable-to-fabd) | `fabd` (bit-exact in every rounding mode) |
| [`mov #0` + `str`/`stp`/`add`/`and`/`csel`/`ccmp`/`adc` use](analyses.md#mov-0--use-foldable-to-zr) | use `wzr`/`xzr` |
| [`mov #-1` + `adc`/`sbc`](analyses.md#mov--1--adcsbc-foldable-to-sbcadc-of-zr) | `sbc`/`adc` of `xzr` |
| [`mov #0` + `mov` copy, the zero still live](analyses.md#mov-0--use-foldable-to-zr) | copy from `xzr` |
| [`mov #C` + `ldr`/`str [xn, xc]`](analyses.md#mov--register-offset-ldrstr-foldable-to-immediate-offset) | `ldr`/`str [xn, #C]` (or `ldur`/`stur`) |
| [`movz` + `movk` of an offset beyond one immediate + `ldr`/`str [xn, xc]`](analyses.md#mov-chain--register-offset-ldrstr-foldable-to-add--immediate-offset) | `add`/`sub xc, xn, #hi, lsl #12` + `ldr`/`str [xc, #lo]` |
| [the same chain read by several `ldr`/`str [xn, xc]`](analyses.md#mov-chain--register-offset-accesses-foldable-to-one-addsub--immediate-offsets) | one `add`/`sub`, every access `[xc, #lo]` |
| [`movz` + `movk` of an address + `ldr`/`str [xc, xzr]` or `[xc, #d]`](analyses.md#mov-chain--ldrstr-at-the-address-foldable-to-a-shorter-chain--immediate-offset) | a shorter chain + `ldr`/`str [xc, #lo]` |
| [`movz` + `movk` + `add xc, xn, xc` + `ldp`/`stp`/`ldr`/`str [xc]`](analyses.md#mov--add--ldpstp-foldable-to-addsub--immediate-offset-ldpstp) | `add`/`sub xc, xn, #hi, lsl #12` + the access at `[xc, #lo]` |
| [`mul` + `add`/`sub`](analyses.md#mul--addsub-foldable-to-maddmsub) | `madd`/`msub` (or `mneg`) |
| [`sxtw`/`uxtw` + 64-bit `mul`/`madd`/`msub` of 32-bit values](analyses.md#sxtwuxtw--mul-foldable-to-smullumull) | `smull`/`umull`/`smaddl`/`smsubl` (and `u` forms), the extension deleted |
| [`smull`/`umull` + `add`/`sub`](analyses.md#smullumull--addsub-foldable-to-smaddlumaddl) | `smaddl`/`umaddl`/`smsubl`/`umsubl` |
| [`neg` + `add`/`sub`](analyses.md#neg--addsub-foldable-to-subadd) | `sub`/`add` |
| [`neg` + `csel`](analyses.md#neg--addsub-foldable-to-subadd) | `csneg` (inverted cond for the then slot) |
| [`mvn` + `csel`](analyses.md#mvn--andorreor-foldable-to-bicorneon) | `csinv` (inverted cond for the then slot) |
| [`add #1` + `csel`](analyses.md#add-1--csel-foldable-to-csinc) | `csinc` (inverted cond for the then slot) |
| [`mvn` + `and`/`orr`/`eor`/`ands`](analyses.md#mvn--andorreor-foldable-to-bicorneon) | `bic`/`orn`/`eon`/`bics` |
| [`add` (shifted or `uxtw`/`sxtw`) + `ldr`/`str [xt]`](analyses.md#add--ldr-foldable-to-register-offset-ldr) | `ldr`/`str [xn, xm{, lsl #s}]` (or `wm, uxtw`/`sxtw {#s}`) |
| [`add x16, x1, x2, lsl #3` + SVE `ld1d`/`st1d` at `[x16]`](analyses.md#add--sve-ld1-foldable-to-scalar-plus-scalar-ld1) | `ld1d z0.d, p0/z, [x1, x2, lsl #3]`: the scalar plus scalar form |
| [`sxtw` + `ldr`/`str [xn, xt]`](analyses.md#sxtw--register-offset-ldr-foldable-into-the-load) | `ldr`/`str [xn, ws, sxtw {#s}]` |
| [`mov wt, ws`/`ubfx xt, xs, #0, #32` + `ldr`/`str [xn, xt]`](analyses.md#zero-extend--register-offset-ldr-foldable-into-the-load) | `ldr`/`str [xn, ws, uxtw {#s}]` |
| [`lsl`/`ubfiz`/`sbfiz` + `ldr`/`str [xn, xt]`](analyses.md#index-shift--register-offset-ldr-foldable-into-the-load) | `ldr`/`str [xn, xs, lsl #s]` (or `ws, uxtw`/`sxtw #s`) |
| [`lsl`/`ubfiz`/`sbfiz`/`sxtw`/`mov wt, ws` read by several `ldr`/`str [xn, xt]`](analyses.md#index-shift-shared-by-register-offset-accesses-foldable-into-each) | every access `[xn, xs, lsl #s]` (or `ws, uxtw`/`sxtw {#s}`), no shift |
| [`lsr`/`asr` + `and #(C << s)` + `ldr`/`str [xn, xt]`](analyses.md#shift--and--register-offset-access-foldable-to-ubfx--scaled-index) | `ubfx` + `ldr`/`str [xn, xt, lsl #s]` |
| [`lsl`/`ubfiz`/`sbfiz` + `add #imm` + `ldr`/`str [xn, xt]`](analyses.md#index-shift--add--register-offset-ldrstr-foldable-to-scaled-register-offset) | `add xt, xn, #imm` + `ldr`/`str [xt, xs, lsl #s]` (or `ws, uxtw`/`sxtw #s`) |
| [`ldrb`/`ldrh`/`ldr` (or `ldrsb`/`ldrsh Wt`) + `sxtb`/`sxth`/`sxtw`](analyses.md#load--sign-extend-foldable-to-ldrsbldrshldrsw) | `ldrsb`/`ldrsh`/`ldrsw` (`Xt` for the re-widened sign loads) |
| [`ldr [sp, #a]` + `and`/`ubfx`/`lsr`/`asr`/extend keeping one aligned byte, halfword or word](analyses.md#load--field-extract-foldable-to-narrower-load) | `ldrb`/`ldrh`/`ldr w` (or `ldrsb`/`ldrsh`/`ldrsw`) at the field's offset |
| [`mov` copy + `cbz`/`cbnz`/`tbz`/`tbnz` or `str`/`stp` of the copy](analyses.md#register-copy--cbztbz-foldable-to-a-branch-on-the-source) | the branch on, or store of, the copy's source |
| [`ldr w`/`x` + `fmov s`/`d` of the loaded register](analyses.md#ldr--fmov-foldable-to-fp-load) | `ldr s`/`d` from the same address |
| [`fmov w`/`x` from FP (or lane 0 moved out) + `str` of it](analyses.md#fmov--str-foldable-to-fp-store) | `str b`/`h`/`s`/`d` of the FP register |
| [`ldr` + `mov` copy of the loaded register](analyses.md#ldr--mov-of-the-loaded-value-foldable-into-the-load) | `ldr` straight into the copy's destination |
| [`add #a` + `ldr`/`str [xt]` (incl. `mov xt, sp`)](analyses.md#add--ldr-foldable-to-immediate-offset-ldr) | `ldr`/`str [xn, #a]` / `ldr [sp]` |
| [`ldr`/`ldp [xn]` + `add`/`sub xn`](analyses.md#ldrstr-or-ldpstp--addsub-foldable-to-post-indexed-form) | `ldr [xn], #±imm` / `ldp [sp], #imm` (post-index) |
| [`add`/`sub xn` + `ldr`/`stp [xn]`](analyses.md#addsub--ldrstr-or-ldpstp-foldable-to-pre-indexed-form) | `ldr [xn, #±imm]!` / `stp [sp, #-imm]!` (pre-index) |
| [`and`/`orr`/`eor`/`sub`/`bic vd, vn, vn`](analyses.md#vector-self-op-identity-andorreorsubbic-vd-vn-vn) | `mov vd, vn` / `movi vd, #0` |
| [`and`/`orr`/`eor`/`add`/`sub`/`mul rd, rn, zr`](analyses.md#zr-operand-alu-spelling-andorreorbicorneonaddsubmul-rd-rn-zr) | `mov rd, rn` / `mov rd, zr` |
| [`and #mask` + `mov #C` + `cmp`](analyses.md#and--mov--cmp-of-a-masked-field-foldable-to-ubfx--cmp-imm) | `ubfx` + `cmp #(C >> tz)` |
| [`mov xd, xs` + `add`/`sub xd, xd, #imm`](analyses.md#mov--addsub-foldable-to-the-original-source) | `add`/`sub xd, xs, #imm` |
| [`mov sp, xn` + a write of `sp` that does not read it](analyses.md#mov-to-sp-overwritten-unread) | delete the `mov` |
| [`mov #C` + `and`/`tst` of an operand whose known bits make C a bitmask](analyses.md#mov--andtst-that-known-bits-make-a-bitmask-immediate) | `and`/`tst #mask` |
| [`add #a` + `ldp`/`stp [xt, #b]`](analyses.md#add--ldpstp-foldable-to-immediate-offset-ldpstp) | `ldp`/`stp [xn, #(a+b)]` |
| [`add #a` + several accesses `[xt, #b]`](analyses.md#add-foldable-into-every-access-it-feeds) | every access rebased on `xn`, the `add` deleted |

</details>

Besides the lint scan the driver has census and audit modes, each
described in [modes.md](modes.md):

| Mode | Reports |
| --- | --- |
| [`-b`, `--bti`](modes.md#bti-landing-pad-verification--b---bti) | whether every indirect-branch target the binary evidences has the `bti` landing pad its BTI note promises |
| [`-k`, `--linkage`](modes.md#linkage-census--k---linkage) | what the link left indirect: calls through the PLT and loads from the GOT, split by whether the binary defines the symbol itself |
| [`-i`, `--isa`](modes.md#isa-census--i---isa) | every instruction by the extension it requires and the architecture version that mandates it: what the binary was compiled for |
| [`-r`, `--registers`](modes.md#register-census--r---registers) | which registers the code names, by role, width and class in the procedure call standard, and the callee-saved registers it stores and reloads |
| [`-o`, `--offsets`](modes.md#offset-census--o---offsets) | which addressing form each load and store uses, and the field offsets none carries, by value: what an `add` or a constant had to form first |
| [`-z`, `--extensions`](modes.md#extension-audit--z---extensions) | definitions whose readers disagree on their width: a 64-bit write read as 32 bits and as a 64-bit address, or a 32-bit write one reader sign-extends and another uses as an address. A heuristic for the zero- and sign-extensions a JIT elided wrongly |
| [`-a pac`](modes.md#audits--a---enable) | return addresses spilled unsigned and unauthenticated or zero-discriminator indirect branches |
| [`-a imm`](modes.md#immediate-misfit-audit--a-imm---enable-imm) | materialized constants that miss their consumer's immediate encoding, by value: the renumbering worklist |
| [`-a const`](modes.md#constant-audit--a-const---enable-const) | materialized constants their consumer could have taken as an immediate, by value |
| [`-a correctness`](modes.md#audits--a---enable) | code suspected wrong: memory accesses that are UNPREDICTABLE because two register fields name one register, SVE `movprfx` before an instruction it cannot prefix, reads of flags or registers a call left undefined, load-exclusive/store-exclusive pairs that break the pairing rules, returns that leave the stack pointer, a callee-saved register or a signed return address wrong, and unwind tables that disagree with the code |
| [`-a fusion`](modes.md#audits--a---enable) | a compare and its conditional branch or select kept apart by instructions that could stand before the compare; cores that fuse the pair need them adjacent |
| [`-a shrinkwrap`](modes.md#audits--a---enable) | returns reached on a path that saved callee-saved registers and used none: the saves a shrink-wrapping compiler would have moved |
| [`-a align`](modes.md#audits--a---enable) | an `stp` of X registers through SP that lies across a 16-byte boundary; a core that splits it there runs two `str` faster |
| [`-d`, `--duplicates`](modes.md#duplicate-code--d---duplicates) | functions that copy one another, exactly and up to constants |
| [`-c`, `--constants`](modes.md#constant-chains--c---constants) | the constants `MOVZ`/`MOVK` chains build, and what they cost |
| [`-l`, `--literals`](modes.md#literal-pools--l---literals) | the literal pools: their loads, entries, placement and alignment, the values pooled more than once, and the loads an immediate would replace |

## Compilation

armlint depends on [Capstone](https://www.capstone-engine.org/) and uses
`pkg-config` to locate it. On macOS:

```sh
brew install capstone
```

On Debian/Ubuntu:

```sh
apt install libcapstone-dev pkg-config
```

Build:

```sh
git clone https://github.com/gaul/armlint.git armlint
cd armlint
make all
```

`make test` runs the unit tests and `make integration-test` the
snapshot suite under `fixtures/`; on an AArch64 host `make rwfuzz-test`
also runs each finding's rewrite natively against the original.
[Tests](design.md#tests) describes them, the exhaustive liveness sweep
and building against Capstone 6.

## Usage

armlint is intended to be part of compiler test suites which should
`#include "armlint.h"` and link `libarmlint.a`. Disassemble the
just-emitted machine code with `check_instructions`; its return value is
the number of opportunities found, which a test can assert is zero:

```c
#include <stdio.h>
#include "armlint.h"   // also includes <capstone/capstone.h>

static void print(void *ctx, const armlint_finding *f, uint64_t vaddr,
                  const uint8_t *bytes)
{
    (void)ctx;
    (void)bytes;   // the finding's encoding, f->insn_count * 4 bytes
    printf("%#llx: %s %s\n", (unsigned long long)vaddr, f->name, f->detail);
}

// code/code_len: the AArch64 bytes to check (e.g. a function the
// compiler just emitted); base_addr is the address they load at.
// Returns the opportunity count (0 == clean), or -1 on a decode error.
int lint(const uint8_t *code, size_t code_len, uint64_t base_addr)
{
    csh handle;
    if (cs_open(CS_ARCH_ARM64, CS_MODE_ARM, &handle) != CS_ERR_OK) {
        return -1;
    }
    cs_option(handle, CS_OPT_DETAIL, CS_OPT_ON);

    int findings = check_instructions(
        handle, code, code_len, base_addr, /*verbose=*/false,
        /*summary=*/NULL,  // or an armlint_summary, for a by-type tally
        /*features=*/0,    // or ARMLINT_FEATURE_CSSC etc.
        /*symbols=*/NULL, /*nsymbols=*/0,    // see armlint_symbol
        print, /*ctx=*/NULL);

    cs_close(&handle);
    return findings;
}
```

The callback is optional -- pass `NULL` to only count -- and is called
once per opportunity with the finding (its name, the rewrite in
`detail` and as `edits`, the instructions it spans in `lines`), the
absolute address of its first instruction and that instruction's
bytes. That is the form needed to join findings against anything else
keyed by address, such as an execution profile. An `armlint_summary`
tallies the findings by type across runs, and
`armlint_summary_skipped` reports the bytes the scan stepped over
without linting, so partial coverage of a data-laden section is not
mistaken for a clean scan. `armlint.h` documents each.

The `armlint` command reads AArch64 binaries (ELF, thin Mach-O, or
universal/fat Mach-O) directly:

```sh
./armlint /bin/ls                 # the lint scan
./armlint -v -f main /bin/foo     # each finding, in one function
./armlint -m cssc /bin/ls         # also suggest CSSC instructions
./armlint -m v8 -l jit.elf        # a V8 JIT dump from tools/perfjit2elf.py,
                                  # with its literal pools
```

Every option has a long name and a one-letter alias, and `armlint
--help` prints the table. The letters shared with x86lint (`-v`, `-A`,
`-f`, `-i`, `-r`, `-o`, `-c`, `-m`, `-a` and `--json`) mean the same
thing in both tools, and so do their long names; `-z` is x86lint's audit too,
which spells it `--zext` and has no sign-extension kind. A value follows its option as the
next argument or joined with `=` (`--function=_main`), and options are
read wherever they stand among the files.

| Option | Effect |
| --- | --- |
| `-v`, `--verbose` | print each finding with its one-line summary |
| `-A`, `--all-bytes` | scan every byte, not only the sized functions |
| `-f FUNC`, `--function FUNC` | scan only the function named FUNC |
| `-b`, `--bti` | also verify the BTI landing pads (ELF) |
| `-k`, `--linkage` | also count the calls through the PLT and the loads from the GOT (ELF) |
| `-i`, `--isa` | an ISA census in place of the lint scan |
| `-r`, `--registers` | a register census in place of the lint scan |
| `-o`, `--offsets` | an offset census in place of the lint scan |
| `-z`, `--extensions` | a zero- and sign-extension audit in place of the lint scan (heuristic) |
| `-d`, `--duplicates` | also report the functions that copy one another |
| `-c`, `--constants` | also report the constants MOVZ/MOVK chains build |
| `-l`, `--literals` | also report the literal pools and their loads |
| `--json` | the findings as a JSON document on stdout |
| `-m FEATURE`, `--assume FEATURE` | the target has FEATURE: `cssc`, `lrcpc2`, `pauth`, `lse`, `cmpbr`, `sha3` or `fp16`; `v8` and `spidermonkey` name a JIT dump; `aapcs64` says calls and returns follow the standard |
| `-a AUDIT`, `--enable AUDIT` | also run the `pac`, `imm`, `const`, `correctness`, `fusion`, `shrinkwrap` or `align` audit |
| `-t CORE`, `--tune CORE` | the audits advise for CORE: `generic`, `cortex-a520`, `cortex-a720`, `cortex-a725`, `cortex-x925`, `neoverse-v3ae`, `apple-m1` or `emag` |
| `-s SLICE`, `--slice SLICE` | the slice of a universal binary: `all`, INDEX or NAME |
| `-L DIR`, `--library-path DIR` | with `-b`, find the libraries it loads in DIR (repeatable) and report their BTI and GCS markers |
| `-h`, `--help` | print this table |

By default the scan of an ELF binary that kept its `.symtab` covers
the function symbols' ranges, since executable sections interleave
literal pools and jump tables that decode cleanly; a stripped binary
and a Mach-O are scanned whole. Linker stubs and PLT sections, and the
words of an object file that a relocation will patch, are always left
out. `-A` scans every byte, `-f NAME` only the function named NAME, and
`-s` picks the slice of a universal binary.
[What the driver scans](design.md#what-the-driver-scans) gives the
reasons.

Pass `-m FEATURE` (`--assume`) to enable the checks whose rewrites
need an instruction-set extension the target must support: `cssc`,
`lrcpc2`, `pauth`, `lse`, `cmpbr`, `sha3` or `fp16`. Three more values
assert a fact about the scanned code rather than the hardware: `-m v8`
and `-m spidermonkey` name a JIT dump from the converters in `tools/`,
and `-m aapcs64` asserts the procedure call standard holds at every
call and return, which lets a temporary's death be proved there.
[Target and input assertions](design.md#target-and-input-assertions--m)
describes each.

Pass `-a pac`, `-a imm`, `-a const`, `-a correctness`, `-a fusion`,
`-a shrinkwrap` or `-a align` (`--enable`) for the audits, whose
findings are review items rather than missed folds; they are among the modes in the table under
[Implemented analyses](#implemented-analyses). Pass `-t CORE`
(`--tune`) to keep the audits whose advice depends on the core to
what that core was measured to reward, and the `stp` fold from a pair
that core runs slower; see [the cores `-t`
names](modes.md#the-cores--t-names).

By default armlint prints a summary: the opportunities by type, most
frequent first, then the ten functions holding the most, then a total
and the instruction count:

```console
$ ./armlint /bin/ls      # Debian 13's coreutils
Optimization opportunities by type:
      43  ADD + LDR foldable to immediate-offset LDR
      36  ADD/SUB immediate chain foldable to one
      25  ADD foldable into every access it feeds
      20  MOV of one-instruction constant foldable to MOV #imm
      10  redundant zero-extension after zeroing op
      ...

Optimization opportunities by function:
      23  0x4920
      18  0xc670
      16  0x1a2c0
      ...
      91  in 71 more functions

198 optimization opportunities in 23986 instructions
```

When the scan stepped over bytes without linting them, a line before
the total says how many.

Pass `-v` to also print each opportunity -- its rewrite and the
instructions it covers -- ahead of the summary:

```console
$ ./armlint -v /bin/ls
...
ADD foldable into every access it feeds at offset: 0x7f0 <0x4920+0x350>: -> rebase the access on x27, deleting the add (3 instructions)
  add x0, x27, #0x3c0
  sturb w1, [x0, #-0xb0]  -> [x27, #0x310]
...
```

The `<...>` names the containing function, by its start address where
the binary kept no name for it, so findings can be triaged per
function. [The report](design.md#the-report) says where the function
boundaries come from and what happens to a finding outside all of
them.

Pass `--json` to replace the human report with the findings as a JSON
document, one object per line inside a `findings` array:

```console
$ ./armlint --json /bin/ls
{"file": "/bin/ls",
  "findings": [
    ...
    {"vaddr": 19568, "check": "ADD foldable into every access it feeds", "detail": "-> rebase the access on x27, deleting the add", "section": ".text", "function_start": 18720, "function_offset": 848, "length": 12, "bytes": "60030f912100805201001538", "text": ["add x0, x27, #0x3c0", "sturb w1, [x0, #-0xb0]  -> [x27, #0x310]"]},
    ...
  ],
  "instructions": 23986,
  "skipped": 0,
  "opportunities": 198
}
```

`vaddr` is the finding's absolute address, so findings join against
an execution profile; `--json` cannot be combined with the other
report modes. [JSON output](design.md#json-output---json) describes
the fields.

Several files may be named. Each gets the report it would get alone,
headed `==> FILE <==`, and a lint run closes with the findings of all
of them by type, which is the question a corpus survey asks. Under
`--json` the documents are the elements of one array, and a file that
could not be read leaves no element.

The exit status follows the grep convention -- 0 for a clean scan, 1
when any opportunity is found, 2 on a tool failure (a bad invocation,
an unreadable or malformed file) -- so armlint can gate a compiler
test suite and CI can tell a dirty scan from a broken run. With
several files it is the worst any file earned. `-b` findings set the
exit status like any other; the `-i`, `-r` and `-o` censuses and the
`-d`, `-c` and `-l` reports are informational and never set it.

## Design

armlint is a peephole analyzer: it decodes each A64 instruction from
its encoding and matches it, or a short window of adjacent
instructions, against a table of checks. Soundness comes before
recall, since a wrong rewrite is worse than a missed one, so every
check errs toward false negatives.

* The instructions of a matched pattern are adjacent, except in the
  few checks that follow one register across a gap; armlint does not
  reorder code.
* A rewrite that deletes the write of a register, or of the flags, is
  reported only when the consumer overwrites it or a bounded forward
  scan proves it dead; every uncertainty resolves toward live.
* A finding is withdrawn when a branch lands inside its window.
* A rewrite that needs an instruction-set extension is reported only
  under the `-m` that says the target has it.
* Findings are opportunities, not guaranteed speedups: each check's
  notes say what its rewrite saves.
* `make rwfuzz-test` runs every finding's rewrite against the original
  on random programs, and a sweep of all 2^32 encodings compares the
  liveness model with Capstone's.

[design.md](design.md) gives the full argument, the driver's
exclusions and the test layers.

## Tools

`tools/` holds the research utilities behind the check backlog and
the JIT measurements, built with `make tools`. [tools.md](tools.md)
describes each.

| Tool | Does |
| --- | --- |
| `pairscan` | counts adjacent-instruction pairs by normalized shape |
| `defuse` | profiles block-local def-to-use distances and multi-instruction redundancies |
| `shapescan.py`, `addpairscan.py` | size a named candidate check with its real operand and range conditions |
| `rwfuzz` | runs each finding's rewrite natively against the original (`make rwfuzz-test`) |
| `ubench`, `ubench_table.py` | time kernels in core cycles per core: fusion, shifted operands, pairs, forwarding (`make tools/ubench`, AArch64 Linux) |
| `tblgen_probe`, `tblgen_audit.py` | check the flag and register model against LLVM's instruction definitions |
| `v8dump2elf.py`, `smdump2elf.py`, `jscdump2elf.py`, `perfjit2elf.py` | turn a JIT's code dumps into an ELF object the driver scans |
| `weigh_findings.py` | weights findings by a `perf` profile |

## Found with armlint

Commits that credit armlint, by project:

* [Firefox (SpiderMonkey)](https://github.com/mozilla-firefox/firefox/search?q=armlint&type=commits)
* [Go](https://github.com/golang/go/search?q=armlint&type=commits)
* [LLVM](https://github.com/llvm/llvm-project/search?q=armlint&type=commits)
* [V8](https://github.com/v8/v8/search?q=armlint&type=commits)
* [VIXL](https://gitlab.arm.com/runtimes/vixl/-/commits/main?search=armlint)
* [WebKit (JavaScriptCore)](https://github.com/WebKit/WebKit/search?q=armlint&type=commits)

## References

* [Analyzing AArch64 and x86-64 machine code with armlint and x86lint](https://gaul.org/talks/analyzing-aarch64-and-x86-64-machine-code.pdf) - LLVM Developers' Meeting talk
* [riscvlint](https://github.com/gaul/riscvlint) - RISC-V equivalent of armlint
* [x86lint](https://github.com/gaul/x86lint) - x86-64 equivalent of armlint
* [Arm A-profile A64 Instruction Set Architecture](https://developer.arm.com/documentation/ddi0602/latest/) - per-instruction reference, including alias conditions
* [Arm Cortex-A optimization guides](https://developer.arm.com/documentation) - per-microarchitecture tuning notes
* [Apple Silicon CPU Optimization Guide](https://developer.apple.com/documentation/apple-silicon/cpu-optimization-guide) - Apple M-series tuning notes
* [Encoding of immediate values on AArch64](https://dinfuehr.com/blog/encoding-of-immediate-values-on-aarch64/) - the bitmask-immediate scheme explained
* [Capstone disassembly framework](https://www.capstone-engine.org/) - library to parse instructions

## License

Copyright (C) 2026 Andrew Gaul

Licensed under the Apache License, Version 2.0
