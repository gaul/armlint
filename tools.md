# Tools

`tools/` holds the research utilities behind the check backlog and
the JIT measurements, built with `make tools`. The
[README](README.md#tools) has a one-line table of them.

## Ranking findings by a profile

A count of findings says how often a compiler emits a shape, not how
often the shape runs. Two tools weigh the findings by a `perf` profile
instead, so that the checks worth a compiler patch come first.

`tools/perfjit2elf.py` converts a perf jitdump -- the `jit-<pid>.dump`
file a JIT writes for `perf record`, as V8 does under `--perf-prof` --
into ELF objects for armlint, and attributes the profile's samples to
the code object that was live at each address when the sample was
taken. `tools/weigh_findings.py` then sums, per check, the samples on
the instructions its findings name:

```console
$ perf record -k mono -e cycles:u d8 --perf-prof cli.js
$ perf script -F time,ip --ns > samples.txt
$ tools/perfjit2elf.py jit-1613573.dump --samples samples.txt \
      -o jit.elf --weights jit.weights
522976 samples, 309354 (59.2%) in 15268 of 89687 code objects
$ ./armlint -m v8 --json jit.elf > findings.json
$ tools/weigh_findings.py findings.json jit.weights
10258 samples on 455357 findings, 1.96% of 522976 (a sample under two findings counts twice)

Optimization opportunities by samples:
  samples  share  sampled   sites  check
     1854  0.35%      534   31903  adjacent LDRs foldable into LDP
     1289  0.25%      215    5626  LDR literal foldable to MOV/FMOV immediate
     1238  0.24%      302   30671  adjacent STRs foldable into STP (reverse order)
      906  0.17%       53    5138  MOV chain + register-offset LDR/STR foldable to ADD + immediate offset
      871  0.17%       18     483  MOV + ADD/SUB foldable to two immediate ADD/SUBs
...
```

That is V8 running JetStream 3 on a Cortex-A76, in November 2026. By
count the list is led by "redundant zero-extension after zeroing op",
with 75,455 findings; it is seventh here. The two-ADD fold has 483
findings and 18 of them hold its samples. `--check TEXT` lists a
check's hottest sites with their rewrites, which is where a patch
starts.

Both tools test themselves with `--selftest`, which `make tools-test`
runs. `perf record -k mono` puts the samples on the clock the jitdump's
timestamps use; without it nothing lines up. A JIT reuses the memory
of code it throws away, so the converter lays the objects out back to
back at addresses of its own rather than at the JIT's, and writes
only the sampled ones unless given `--all`. The weights file is
plain text, `ADDRESS SAMPLES` a line with an optional `total N`, in
the address space of the JSON's `vaddr`, so a profile of a binary on
disk can be weighed too once its addresses have the load bias taken
off.

Two cautions. A finding's weight is an upper bound on what its
rewrite touches, not the time it would save: a sample lands on the
instruction that was waiting to retire, which is often the one after
a cache-missing load or a taken branch. And the profile shows what
the findings do not cover: in the run above the hottest avoidable
sequence, a double-to-int32 conversion with its slow-path call
inline, was no finding at all.

## Microbenchmarks

A finding is a rewrite armlint can prove equivalent, not one it can
prove faster, and what a core fuses, forwards or renames away differs
from core to core. `tools/ubench` (`make tools/ubench`, on AArch64
Linux; it needs no Capstone) times such questions in core cycles. It is
a port of x86lint's tool of the same name.

The kernels are in `tools/ubench_kernels.S`. A kernel is a loop whose
body is the code under test, unrolled to 16 or 32 operations; the
kernels of one *group* are the variants of one question, and the first
is the baseline. The file's header says how to add a group: a body
macro and one `KERNEL` line per variant, which also registers it. Each
repetition times every variant of a group once, in a fresh random
order, and the report gives each variant's cycles per operation and the
median over repetitions of its ratio to the baseline *in the same
repetition*, so a clock that moves between repetitions -- a neighbour
on a shared host, a governor -- cancels. Every kernel also runs with
its loop at each of eight offsets in a 64-byte line (`-a`), from copies
in an executable buffer.

Time is `CLOCK_MONOTONIC_RAW`, converted to core cycles by a
calibration kernel, a chain of dependent register `ADD`s at one cycle
each, timed before and after every group in every repetition. That
needs no performance counters: of the hosts below the Apple M1 under
Asahi and the Cortex-A725 and A720 gave none. Where `perf_event_open`
works ubench reads user-mode cycles too, as a check: the chain counts
1.000 cycles per `ADD` on the Cortex-X925, the Neoverse V3AE and the
eMAG, and the calibrated cycles sit within 0.1% of the counted ones at
the median. `-c CPU` pins the run, which on a big.LITTLE system picks
the core kind; the `# cpu` line names the core from its MIDR.

```
tools/ubench -l                  # groups and kernels
tools/ubench -c 7 fuse addr_lsl  # groups by name prefix, pinned to CPU 7
tools/ubench -c 7 -t > x925.tsv  # every group, as a table
tools/ubench_table.py [-r] [GROUP] tools/ubench_results/*.tsv
```

`tools/ubench_results/` holds one `-t` run per core kind, taken
2026-12-23 on the GCC Compile Farm (cfarm107 for the Cortex-X925 and
A725, cfarm30 for the A720 and A520, cfarm109 for the Neoverse V3AE,
cfarm103 for the Apple M1, cfarm185 for the eMAG). They are single runs
on shared machines, of 21 repetitions by 8 offsets each; the A720's is
a second run, the first having been taken while its clock moved
between 0.7 and 2.5 GHz, which left a dozen cells off by more than the
pairing could absorb. A
representative part, in cycles per operation, median over the offsets:

| group / kernel | X925 | A725 | A720 | A520 | V3AE | Firestorm | Icestorm | eMAG |
|---|---|---|---|---|---|---|---|---|
| `fuse_cmp_bcc` adjacent | 0.62 | 1.03 | 1.03 | 2.53 | 0.69 | 0.86 | 1.77 | 2.53 |
| `fuse_cmp_bcc` split | 0.76 | 1.42 | 1.47 | 2.53 | 1.00 | 1.01 | 2.03 | 2.54 |
| `fuse_adds_bcc` adjacent | 0.76 | 1.42 | 1.46 | 2.53 | 0.77 | 0.85 | 1.77 | 2.53 |
| `fuse_add_cbz` adjacent | 0.76 | 1.42 | 1.46 | 2.53 | 1.00 | 0.86 | 1.77 | 2.54 |
| `fuse_cmp_csel` adjacent | 0.82 | 1.52 | 1.52 | 3.03 | 1.06 | 1.01 | 2.03 | 3.03 |
| `fuse_cmp_csel` split | 0.81 | 1.52 | 1.52 | 3.02 | 1.00 | 1.01 | 2.03 | 3.03 |
| `fuse_cmpw_cselw` adjacent | 0.94 | 1.27 | 1.27 | 3.03 | 0.73 | 1.01 | 2.03 | 3.03 |
| `fuse_cmpw_cselw` split | 0.80 | 1.52 | 1.52 | 3.02 | 1.00 | 1.01 | 2.03 | 3.03 |
| `fuse_aese_aesmc` adjacent | 2.00 | 2.00 | 2.00 | 3.99 | 2.00 | 3.25 | 3.00 | 7.00 |
| `fuse_aese_aesmc` split | 4.00 | 4.00 | 4.00 | 6.00 | 4.00 | 5.00 | 5.00 | 7.00 |
| `alu_lsl` reg | 1.00 | 1.00 | 1.00 | 1.00 | 1.00 | 1.00 | 1.00 | 1.00 |
| `alu_lsl` lsl4 | 1.00 | 1.00 | 1.00 | 2.00 | 1.00 | 2.00 | 2.00 | 2.00 |
| `alu_lsl` lsl5 | 2.00 | 2.00 | 2.00 | 2.00 | 2.00 | 2.00 | 2.00 | 3.00 |
| `addr_lsl` h_lsl0 | 4.00 | 4.00 | 4.00 | 2.98 | 4.29 | 4.00 | 4.00 | 5.00 |
| `addr_lsl` h_lsl1 | 4.00 | 4.00 | 4.00 | 3.00 | 4.28 | 4.00 | 4.00 | 6.00 |
| `pair_align_store` stp_16 | 0.50 | 0.50 | 0.50 | 1.00 | 0.50 | 0.50 | 1.00 | 2.00 |
| `pair_align_store` stp_8 | 0.50 | 0.50 | 0.50 | 3.10 | 0.50 | 0.50 | 1.00 | 2.00 |
| `pair_align_store` str2_8 | 1.00 | 1.00 | 1.00 | 1.99 | 1.00 | 1.00 | 2.00 | 2.00 |
| `pair_fwd_q` str2_ldr2 | 7.93 | 6.04 | 6.05 | 5.05 | 6.88 | 5.00 | 6.00 | 11.00 |
| `pair_fwd_q` stp_ldr2 | 8.24 | 10.00 | 10.00 | 5.07 | 7.53 | 5.00 | 6.00 | 11.00 |
| `forward` x_x | 5.74 | 5.00 | 5.00 | 3.99 | 5.32 | 4.58 | 5.62 | 4.50 |
| `forward` x_b3 | 5.73 | 11.02 | 11.02 | 3.99 | 10.51 | 4.58 | 5.62 | 4.50 |
| `forward` b_x | 5.90 | 5.06 | 5.07 | 3.95 | 10.57 | 4.62 | 5.62 | 27.00 |
| `cross_load` aligned | 0.25 | 0.42 | 0.42 | 0.56 | 0.33 | 0.33 | 0.50 | 1.00 |
| `cross_load` page | 0.50 | 20.54 | 16.01 | 2.00 | 0.67 | 0.51 | 0.50 | 3.00 |
| `cross_store` page | 14.04 | 8.00 | 8.00 | 3.01 | 12.65 | 0.50 | 1.00 | 2.00 |

The two fusion rows and the `STP` alignment row are the table behind
`armlint -t CORE`, which keeps the fusion and alignment audits to
what the named core rewards ([the cores `-t`
names](modes.md#the-cores--t-names)).

What they say, against the tuning features LLVM's
`AArch64Processors.td` gives these cores (checkout `cf95bf6ec909`):

* **Compare and branch.** `CMP`, `CMN` and `TST` fuse with `B.cond` on
  every out-of-order Arm core measured and on both M1 cores; the A520
  and the eMAG fuse nothing. LLVM's Cortex-X925 entry lacks
  `cmp-bcc-fusion`, and the X925 fuses the pair (0.62 against 0.76).
  A flag-setting `ADDS` or `ANDS` that keeps its result, and `ADD` or
  `AND` before `CBZ`, `CBNZ` or `TBNZ`, fuse on the M1 only.
* **Compare and select.** LLVM gives `fuse-csel` and `fuse-cset` to all
  five big Arm cores here and `fuse-csel` to the M1, and its predicate
  admits both widths. Measured, the 32-bit pair fuses on the A725, A720
  and V3AE, the 64-bit pair fuses nowhere, and the M1 fuses neither. A
  chain through the pair is two cycles everywhere, adjacent or split,
  so the fusion saves a micro-op and no latency. On the X925 the
  adjacent 32-bit pair is slower than the split one in this kernel
  (0.94 against 0.80, in both the `csel` and the `cset` group); that is
  not understood.
* **`ADRP`+`ADD` and `MOVZ`+`MOVK`** show no difference adjacent or
  split on any core but Icestorm (`MOVZ`+`MOVK`, 1.53 against 1.69). The
  kernels bound a pair by rename width or ALU ports, so a fusion that
  saves neither would not show.
* **Shifted operands.** `ADD` with `LSL` of 1 to 4 is free on the X925,
  A725, A720 and V3AE and costs a cycle on the A520, both M1 cores and
  the eMAG; larger shifts, `ASR`, and any extended operand (`UXTW`,
  `SXTW`, even unshifted) cost a cycle everywhere but the eMAG's
  unshifted `UXTW`. In an address, `LSL` of 1, 2 or 3 matching the
  access size is free on everything measured except the eMAG's
  `LSL #1`; `LSL #4` on a 16-byte load costs about a cycle on every
  core but the A520, which is what the separate `LSL` would cost. No
  core LLVM marks `addr-lsl-slow-14` was reachable. A split `LSL` and
  load is never faster than the folded form.
* **Pairs.** On the A520 an `STP` of X registers at 8 mod 16 takes 3.1
  cycles where two `STR`s take 2.0 and the aligned pair 1.0; LLVM has
  `stp-aligned-only` for the Ampere-1 family alone. On the A725 and
  A720 a load of either half of an `STP` of Q registers does not
  forward (10 cycles against 6 after two `STR`s).
* **Forwarding and placement.** A narrow load inside a wider store, or
  a wide load over a narrow one, fails to forward on the A725, A720 and
  V3AE in one direction or both, on the X925 only when the narrow store
  is not at the load's first byte, and never on the A520 or the M1; the
  eMAG takes 27 cycles. A page-crossing load costs 16 to 20 cycles on
  the A720 and A725 and a page-crossing store 8 to 14 on every big Arm
  core; a misaligned access inside a line is free except a 16-byte
  store on the A520 and an 8-byte store on the eMAG.
* **Zeroing and moves.** `MOV x, #0` and `MOV x, xzr` break the
  dependency on every core; `EOR x, x, x` does on none. `MOV` between X
  registers is mostly eliminated on the out-of-order Arm cores and the
  M1 and not at all on the A520 or eMAG; `FMOV d, d` is eliminated
  nowhere.

Not covered: the Cortex-A76 and Neoverse N1 hosts (cfarm423 to 426)
refused connections on the day, so the `addr-lsl-slow-14` list is
untested, and one figure is unexplained: on the X925 and V3AE two
16-byte stores to the first 32 bytes of a page take 3 cycles where the
same stores 16 bytes on take 1 (`pair_store_q`).

## Mining tools

`tools/` holds the research utilities that feed armlint's check
backlog -- and one that checks the checks -- built separately with
`make tools`:

* `tools/pairscan` counts adjacent-instruction pairs by normalized
  shape (registers collapsed to classes, immediates to `#0`/`#i`)
  across the executable sections of ELF and Mach-O binaries,
  surfacing frequent patterns worth a new check. `-e SUBSTR` prints
  example sites for shapes matching a substring.
* `tools/defuse` profiles block-local def-to-use distances (how far a
  value's sole consumer sits from its producer) and multi-instruction
  redundancies no pair statistic can see: dead definitions, redundant
  reloads of the same address, re-materialized constants, and zero
  compares of a value whose producer could have set the flags.
* `tools/shapescan.py` counts a fixed list of *specific* candidates --
  the rows TODO.md tracks -- with their real operand, range and
  encodability conditions applied, which is what separates a
  population from a pair count. `adrp` + `add` is the standing
  example: 753,648 adjacent dependent pairs across the corpus, of
  which 43,434 have a target inside ADR's reach. Run
  `tools/shapescan.py --selftest` first: it assembles every reference
  instance with clang and checks each mask in both directions -- that
  it matches no instruction belonging to another mask, and that it
  matches every spelling of its own listed in `ALSO`. The second half
  is the one that matters most, because a mask too narrow to see the
  `stur`, the `ldp q`, or the 64-bit form of its shape reports a small
  number rather than a wrong one, and nothing looks broken.
  `-e SHAPE` prints example sites. Needs numpy.
* `tools/addpairscan.py` sizes the ADD-immediate + `LDP`/`STP` family,
  which one shape mask cannot split honestly: the half whose combined
  offset fits the pair's signed, pre-scaled `imm7` folds two
  instructions into one, while the half that overflows it can only be
  split into two singles at no size saving. 8,775 against 17,565
  across the corpus. Carries its own `--selftest`; needs numpy.
* `tools/rwfuzz` checks armlint's advice by running it. It generates
  random AArch64 programs, applies the rewrite of every finding in
  them to a copy, and runs original and rewrite natively from the same
  random registers, vector registers, flags and memory: any difference
  is a soundness bug. Every finding states its rewrite as edits to its
  window (`armlint_edit`), spelled as the advice is, and rwfuzz
  assembles them with the host's assembler, so any check's advice can
  be run and what runs is what a reader sees. `tools/rwfuzz all`
  plants shapes for every check family, weighted to raise the rarely
  found kinds, and reports by finding name; a mode per check (`zext`,
  `ccmp`, `cbc`, ...) or per family (`mem`, `arith`, `fp`, `lse`,
  `frame`) narrows that, and `-f NAME` narrows it to one finding over
  the same programs. `-t NAME` instead plants only the shapes that
  yield NAME, to run one kind hard, and `-C` runs nothing but reports
  which shape yields which kinds, what wants work, and a new weight
  table. `all` and the family modes run one in 8 of the findings the
  random filler produces in nearly every program (dead writes,
  branches to the next instruction, unread flags, constant folds), and
  `all` one in 8 of its control rewrites, so that the time goes to the
  rarer kinds. `-j JOBS` runs the programs in that many worker
  processes; each program has its own seed and its code and memory
  fixed addresses, so the output is the same for any JOBS. A control
  arm applies a rewrite where armlint refused to, so a harness that
  stopped seeing differences would show it. Needs an AArch64 host,
  since the programs run natively, and a C compiler driver that
  assembles (`RWFUZZ_CC`, default `cc`); links `libarmlint.a`.
  It turns on each feature-gated family (`-m cssc`, `-m cmpbr`, ...)
  only where the host runs its instructions, so on a host without
  CSSC the four CSSC checks' shapes are planted and none folds. QEMU's
  user-mode emulation is a host that has it: on AArch64 Linux, with
  the tools built as usual,

  ```
  qemu-aarch64 -cpu max ./tools/rwfuzz -j 10 -n 400000 -t '(CSSC)' all
  ```

  runs the MAX/MIN, ABS, CTZ and CNT rewrites, about four minutes for
  those 400,000 programs in a Linux container on an M4. Only rwfuzz
  itself is emulated; the assembler it calls runs natively. QEMU 8.1
  or later is needed: rwfuzz on Linux writes its code through one
  mapping and runs it from another, and older versions do not drop
  their translation of the second when the first is written.
* `tools/tblgen_audit.py` checks armlint's flag and register model
  against LLVM's own instruction definitions. `llvm-tblgen --dump-json`
  on `AArch64.td` lists every A64 instruction with its encoding and
  its implicit NZCV and register defs and uses; the tool builds one
  word per record, has `tools/tblgen_probe` print Capstone's access
  lists next to armlint's classifiers for it, and then runs armlint
  itself over `mov ; W ; cbz`, `mov ; W ; mov` and `cmp ; b.ne ; W ;
  b.ne` probes, where a finding means a write or a read of W's went
  unmodelled. That second step is what proves a blind spot, since
  armlint already corrects much of what Capstone omits. It found
  FJCVTZS, SUBPS, the SVE compares and the MOPS source pointer;
  `--masks` derives the encoding masks for a new family. Needs a built
  `llvm-tblgen` and clang.

The workflow that produced several of the current checks: compile a
representative corpus, run `pairscan` to rank pair shapes, classify
the top shapes as by-design or foldable, then use `defuse` to decide
whether a candidate needs adjacency only or a liveness window, and
`shapescan.py` to size the survivor with its real conditions applied
before writing any code. `pairscan` and `defuse` lean on Capstone's
register-access model, which mis-reports the compare aliases
(`CMP`/`CMN`/`TST` mark their first operand as a write); `defuse`
corrects for this, and armlint's own checks decode the raw encodings
precisely to avoid that class of problem. `shapescan.py` decodes raw
encodings for the same reason, and self-tests them because that is
where its own bugs live: every wrong figure it has produced came from
a mask one bit too loose or a destination modelled as write-only when
the instruction merges into it.
