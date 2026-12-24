# Census and audit modes

The reports the driver produces besides the lint scan: verdicts on the
binary's hardening, censuses of what its code uses, and audits whose
findings are review items rather than rewrites. The
[README](README.md#usage) lists the options.

## BTI landing-pad verification (`-b`, `--bti`)

With FEAT_BTI enforced, an indirect `br` or `blr` must land on a
`bti` whose targets admit it or the CPU raises a Branch Target
exception. The loader turns enforcement on, mapping the code
`PROT_BTI`, when the binary's GNU property note
(`.note.gnu.property`, `GNU_PROPERTY_AARCH64_FEATURE_1_AND`) carries
the BTI bit, so a binary makes two claims that can drift apart: the
note says "every indirect target is padded," and the code either
honours that or does not. `armlint -b` cross-checks them, the way
[x86lint](https://github.com/gaul/x86lint)'s `-e` does for
`ENDBR64`.

Which addresses an indirect branch can reach is not a property of
the instruction stream -- nothing in the bytes distinguishes a
landing site from fall-through code, which is why this is a driver
pass over the ELF metadata rather than a check in the
[table of analyses](README.md#implemented-analyses).
A linked binary evidences a checkable subset of its indirect
targets:

* the entry point (`e_entry`) of a program with a `PT_INTERP`
  interpreter -- `ld.so` transfers to it with an indirect branch. A
  kernel-entered binary (static, static-PIE, `ld.so` itself) owes no
  pad there;
* `.init` and `.fini` (`DT_INIT`/`DT_FINI`), called through pointers;
* every `.preinit_array`/`.init_array`/`.fini_array` slot;
* `R_AARCH64_JUMP_SLOT` and `R_AARCH64_GLOB_DAT` relocations
  resolving to a definition in the same binary -- the slot's runtime
  value is that entry;
* `R_AARCH64_IRELATIVE` -- the loader calls the ifunc resolver
  indirectly;
* every defined dynamic function symbol -- a cross-object call
  always arrives through the caller's PLT or GOT;
* absolute-address relocations (`R_AARCH64_RELATIVE`,
  `R_AARCH64_ABS64`, and the packed `SHT_RELR` form) whose baked
  pointer lands in an executable section -- vtables and callback
  tables.

The last class proves only that the address is *taken*, not that it
is branched to, so it counts only when the pointer addresses a
function entry known to `.symtab` or `.dynsym`; a compare-only label
is `NOTYPE` and drops out, and a stripped binary loses this one
evidence class (the tool's usual trade: a false negative over a
false claim). The converse check -- flagging a *superfluous* `bti`
-- is not attempted, since a target materialized by `adrp`+`add`
leaves no relocation behind and absence of evidence proves nothing.

Every evidenced target is entered by a call or through a PLT: the
loader's `blr` into the entry point, init/fini and resolvers, a GOT
slot's `blr`, a PLT entry's `br x16`/`x17`. `bti c` admits all of
those (`br` is permitted when it comes through `x16` or `x17`, which
is why a PLT branches that way and why compilers' indirect tail
calls use those registers under `-mbranch-protection`), as do
`bti jc` and the `paciasp`/`pacibsp` a pac-ret prologue opens with. A
`bti j` admits `br` alone and is reported as a pad of the wrong
flavour -- a verdict x86, with its one `ENDBR64`, cannot express.

Four verdicts, reconciling the pads against the note:

* BTI declared, all targets padded -- clean;
* BTI declared, some target bare or `bti j` -- each miss is printed
  with its address, symbol and evidence (a Branch Target exception
  the moment the pages are mapped `PROT_BTI`);
* BTI not declared, but the targets carry pads -- the compiler
  emitted them and the link lost it: the linker ANDs the property
  across all inputs, so a single object built without
  `-mbranch-protection` silently disarms enforcement for the whole
  binary. One finding; `-v` lists any targets without pads (in a
  poisoned link, usually the culprit object's);
* no declaration, no pads -- not a BTI binary; nothing to hold it
  to, no findings.

Pads at the targets alone do not make the third verdict. A
distribution built for BTI ships its C startup files (`_start`,
`.init`/`.fini`, `frame_dummy`) and static runtime pieces (libgcc's
outline-atomics and CPU-feature constructors) with pads, and links
them into everything, so a Rust program's entry point and init
arrays have pads that its own code never had. `-b` therefore also
counts the functions -- from `.symtab`, else from the FDEs in
`.eh_frame` (a stripped binary) when they cover a fifth of the code
or more, else the exports -- that begin with a pad a call admits. Where fewer than 10% do, the verdict is not a BTI
binary, with both counts, and no finding:

```
BTI: no BTI in the property note; 7 of 8 indirect branch targets begin with a BTI c, but only 28 of 5152 functions do -- startup or runtime objects built for BTI, linked into code that was not; not a BTI binary
```

On Fedora 45 and Ubuntu 26.10 the split is wide: the Rust programs,
Ubuntu's clang-built libxul and its perf have pads at under 2% of
their functions, and every C binary whose note was really lost has
them at 58% or more (13% in Ubuntu's libnode, whose V8 was built
without). A Go program is recognized by its `.go.buildinfo`: Go code
has no landing pads and no FDEs, so a stripped one's function count
covers only the C it links, and the verdict is again not a BTI
binary.

The same word carries the pac-ret and GCS bits, so `-b` reports them
in the same pass: `-mbranch-protection=standard` emits BTI and
pac-ret together, and an asymmetric declaration earns a line. Those
lines are informational and never set the exit status -- the note's
pac-ret claim is about every input object having signed, which a
linked binary's instruction stream cannot be held to (a leaf
function legitimately never signs; the `-a pac` audit judges that
function by function). In the annotation-lost verdict the pads
evidence branch protection only, so the line states the bit's
absence without claiming a loss.

A binary's own note settles neither protection for the process it
runs in. glibc maps each object `PROT_BTI` by that object's note, so a
library without the BTI marker runs unguarded beside guarded ones. GCS
is the whole process's: under `glibc.cpu.aarch64_gcs=2` ("optional")
one object without the marker keeps it off for everything, and `=1`
("enforced") refuses to start. Given where its libraries are, `-b`
answers both, following `DT_NEEDED` breadth-first as ld.so does. It
searches each needing object's `$ORIGIN` run-path entries first, then
each `-L DIR` in order, and looks up the program interpreter by its
base name. The first AArch64 ELF64 file of a name wins, and any other
file of that name is skipped, as ld.so skips an x86-64 library in the
wrong directory. Fedora 45's qemu, with its libraries copied out of
the distribution:

```
$ armlint -b -L lib bin/qemu
...
Libraries: 70 loaded, all found under the library path
GCS: 6 of the 71 objects, itself included, lack the GCS marker, which keeps GCS off for a process that maps them: libgnutls.so.30, libpixman-1.so.0, libnettle.so.9, libgmp.so.10, libffi.so.8, libcrypto.so.4
BTI: 2 of the 71 objects, itself included, lack the BTI marker, each mapped without PROT_BTI: libgnutls.so.30, libnettle.so.9
```

`-v` lists each object, where it was found and its markers, as ldd
does. A run-path entry not relative to `$ORIGIN` names a directory on
the system the binary was built for, not necessarily the one armlint
runs on, and is not searched. A library that cannot be found is
named, and the counts then cover the objects found. Like the PAC and
GCS lines, these never set the exit status. On the survey's programs
they match its count from ldd and `readelf -n` exactly: qemu 6 of 71,
NetworkManager 5 of 55, cc1 1 of 9 (libgmp).

An object file gets verdicts of its own. The linker ANDs the
property word over its inputs, so one input without the BTI, PAC or
GCS bit clears it from the binary, and the binary can only show that
the bit is gone. In five of Fedora 45's lost notes every target had
its pad: the culprit was an input with nothing to point at, like the
empty `huf_decompress_amd64.S` whose hand-written note keeps GCS out
of Ubuntu's libzstd. Run over a build's objects, `-b` holds each to
its note with the evidence an object has: its global functions,
which a caller elsewhere may reach through a PLT, and the functions a
relocation other than a branch's takes the address of (outside
`.eh_frame`). A last line names what a link with it loses:

```
BTI: relocatable object; no function an indirect branch may reach, nothing to check
Link: the property note declares BTI and PAC; a binary this object is linked into loses GCS
```

Pads without the note make a finding, as a lost note does in a linked
binary. A PACIASP alone is no evidence of a BTI build there, though a
call may land on it: pac-ret code opens with one either way. All
twelve kernel modules of the survey read "not built for BTI", their
notes declaring PAC alone, and in eleven the functions' PACIASPs are
the only pads ("only pac-ret's PACIASP"). Mach-O has no BTI -- arm64e's
branch protection is pointer authentication, the `-a pac` audit's
subject -- so `-b` applies to ELF alone. The library exports the
single-site predicate (`armlint_bti_landing`); the evidence
collection lives in the driver, and `scripts/driver_test.sh` checks
every evidence class and verdict against shared objects it writes
itself.

## Linkage census (`-k`, `--linkage`)

`armlint -k` adds a count of what the link left indirect in an ELF
executable or shared library: the calls that reach their function
through a PLT entry, and the loads that fetch an address from the GOT
before using it. Each is split by whether the symbol behind it is one
the binary defines itself.

```
$ armlint -k /usr/lib/aarch64-linux-gnu/libcrypto.so.3
...
linkage: 58423 direct calls, 48640 of them through the PLT (83.3%)
  PLT entries                                       3375
    for a function defined here                     3186
  calls and tail calls through the PLT             51364
    to a function defined here                     47640
    to a function defined elsewhere                 3724
  loads from the GOT                                4833
    of a symbol defined elsewhere                   3397
      of them the stack guard                       3382
    of a symbol defined here                         481
    of an address no symbol names                    955
    of a thread-local offset or descriptor             0
  defined here and called through the PLT:
        5705  ERR_new
        5061  ERR_set_debug
        4889  ERR_set_error
        1731  CRYPTO_free
         752  OPENSSL_sk_num
    ... and 3181 more (-v lists 20)
```

What each line means for the build:

* A call through the PLT **to a function defined here** is the price
  of leaving the function preemptible: the caller and callee are in
  one library, and the call still runs an `adrp`, a load and an
  indirect branch so that another library could replace the callee.
  `-Wl,-Bsymbolic` or `-Bsymbolic-functions`, `-fno-semantic-interposition`
  with protected or hidden visibility, or a hidden alias for internal
  callers binds them directly.
* A GOT load **of a symbol defined here** is the same for data, and
  for a function whose address is taken.
* A GOT load **of an address no symbol names** fills its slot with a
  local address (a RELATIVE relocation, or none): the `adrp` and `ldr`
  could have been an `adrp` and `add`. The linker makes that
  relaxation when both instructions carry the GOT relocations and
  the target is in reach; objects from an older assembler, or a pair
  the compiler split, keep the load.
* Calls and loads **defined elsewhere** are what dynamic linking
  costs and nothing in this binary changes them. The stack guard is
  counted apart because it is most of them wherever the stack
  protector is on: one load at the entry of each protected function
  and one at each exit.
* The thread-local line counts loads of a TLS offset (initial-exec)
  or descriptor (the model a library loaded late needs).

`-v` lengthens the two lists to 20 and adds the symbols defined
elsewhere. The census is informational and does not change the exit
status.

Site counts on Raspberry Pi OS (Debian 13), 2026-12-21:

| Binary | `bl` | through the PLT | to a function defined here | GOT loads | stack guard | defined here | no symbol |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| libxul.so | 1,920,112 | 528,227 (27.5%) | 0 | 266,849 | 196,381 | 0 | 2,751 |
| libLLVM.so.19.1 | 844,031 | 198,187 (23.5%) | 0 | 138,992 | 91,315 | 26,407 | 14,578 |
| libcrypto.so.3 | 58,423 | 48,640 (83.3%) | 47,640 | 4,833 | 3,382 | 481 | 955 |
| python3.13 | 53,739 | 3,692 (6.9%) | 0 | 3 | 0 | 0 | 0 |
| libc.so.6 | 13,966 | 1,675 (12.0%) | 1,694 | 3,860 | 1,866 | 203 | 70 |

The to-a-function-defined-here column includes tail calls, which the
`bl` columns do not.

* libcrypto is the outlier: five calls in six go through the PLT to
  a function libcrypto defines. Upstream OpenSSL links its shared
  libraries with `-Wl,-Bsymbolic` (`Configurations/shared-info.pl`),
  which binds them. Debian removed the flag with a patch,
  `no-symbolic.patch`, dated 2017 and still in the 3.5 package of
  Debian 13; the packaging for unstable dropped the patch in
  September 2025, so later packages link as upstream does.
* libc's are `malloc`, `free`, `realloc` and `calloc`, the functions
  a program may replace.
* libLLVM's GOT loads of its own symbols are mostly vtables and the
  analysis keys, which default visibility leaves preemptible.

Limits:

* The counts are of sites. Nothing here says how often a site runs.
* A GOT load is found where the scan can follow an `adrp`, or an
  `adrp` and an `add` of an immediate, to a 64-bit `ldr` through the
  same register in straight-line code. A load whose page address
  crosses a branch target or sits in a register over a call that
  does not preserve it is not counted.
* "Defined here" is the dynamic symbol table's answer, so it covers
  exported symbols. A hidden function never has a PLT entry.
* The PLT is recognized by its entries' `adrp x16` and `ldr x17`, the
  form GNU ld and lld write. A relocatable object has no linkage yet,
  and Mach-O is not read.

## ISA census (`-i`, `--isa`)

`armlint -i` replaces the lint scan with a census: every instruction in
the binary's executable sections, attributed to the FEAT_* group it
requires, each group carrying the architecture version it became
*mandatory* at -- LSE and CRC32 at Armv8.1, LRCPC/FCMA/JSCVT and the
register-form PAC at 8.3, DotProd/LRCPC2/FlagM at 8.4, up through the
MOPS memcpy instructions at 8.8. The resulting ladder answers "what was
this binary compiled for": a `-march=armv8.1-a` build shows LSE atomics
woven through every mutex, a baseline build shows LDXR/STXR loops with
LSE only inside the outline-atomics helpers, which the census lists on
a line of their own.

```console
$ ./armlint -i libc.so.6
ISA census: 275103 instructions, 1 undecodable words skipped
  Armv8.0 baseline: 275043
  mandatory from Armv8.1: none
  mandatory from Armv8.3: none
  ...
  optional features: none
  behind run-time dispatch: LSE (21)
  branch protection (hint space): BTI (21), PAC (18)
  highest mandatory-from level: Armv8.0 baseline
```

Four groups never raise the ladder, each for a soundness reason of its
own. Features that never become mandatory in the v8 line (the crypto
extensions, FP16, SVE, MTE) are listed as *optional*: any of them can
be bolted onto an old target with a single `+feature` flag, so their
presence says nothing about `-march`. The hint-space branch-protection
forms (PACIASP/AUTIASP/BTI/XPACLRI) execute as NOPs on cores without
the extension -- `-mbranch-protection=standard` emits them precisely so
the binary stays v8.0-compatible -- so they get their own line and no
version claim; only the register-form PAC instructions (PACIA, RETAA,
BRAA, ...) evidence a real Armv8.3 target. The outline-atomics helpers
(`__aarch64_cas4_acq` and the rest, which every `-moutline-atomics`
build links -- GCC's default on AArch64 Linux since GCC 10) test for LSE
before using it, with one macro that libgcc, compiler-rt and Rust's
compiler_builtins share: `adrp xT ; ldrb wT, [xT, #lo12] ; cbz wT` and
the LSE instruction. An LSE instruction right after those three words
runs only on a core that has it, so it is listed as *behind run-time
dispatch*: on Fedora 45 and Ubuntu 26.10 the helpers alone put 53 and 49
Armv8.0 binaries at Armv8.1. Go makes the same choice inline before
every atomic, in its compiler's code and its runtime's assembly: a
flag byte loaded with `ldrb`, a `tbz wT, #0` (or `cbz wT`) on it to an
LL/SC loop, up to four words setting up the operands, then the LSE
instruction. That is listed behind run-time dispatch too when the
branch target opens with an exclusive load, since both arms doing the
operation is what makes it a dispatch rather than an atomic under a
condition. All of Go's LSE goes there: 1317 instructions in Fedora
45's go, 2950 in its podman. Both still read Armv8.1, from twelve
CRC32 instructions in hash/crc32's assembly, which Go picks by
function at startup. And an undecodable word is either data in text
or an extension this Capstone build cannot decode, so the skipped
count bounds what the census could have missed.

Otherwise the census reports presence, not requirement: other
dispatched fast paths -- an ifunc choosing a function, or Go's
hash/crc32 choosing its assembly -- count even though the binary runs
without them.

Data in an executable section decodes as whatever it happens to
encode, so the census leaves out what it can tell is data. The words a
PC-relative literal load reads are a literal pool and are never
counted. And where an ELF binary kept its `.symtab`, the words no
symbol claims are counted only where control reaches them: where a
branch or `adr` in counted code lands, or where counted code falls into
a gap longer than alignment padding, up to the instruction control
cannot run past. That keeps the helpers hand-written assembly leaves
without a symbol (x264 has some 2,800 instructions of them) and drops
padding, tables, and the header word ART puts before each compiled
method -- which alone read as 42,271 SVE instructions in one app's
`.odex`, none of them real. The census says how many words it left
out, and `-A` counts every word:

```
  680042 words outside the function symbols left out: no branch reaches them (-A counts every word)
```

A stripped binary has no such map. Treat small exotic tallies in one
with many skipped words with suspicion -- string pools embedded in text
sometimes decode as valid SVE or atomics -- and use `-v`, which prints
up to four sample addresses per feature, to check a surprising tally in
a disassembler before believing it.

When the binary carries function boundaries (Mach-O
`LC_FUNCTION_STARTS`/`nlist`, ELF `.symtab`, or in a stripped ELF
binary the FDEs of `.eh_frame` with `.dynsym`'s names -- the same
sources that symbolize `-v` findings), the census adds per-function
pac-ret coverage:

```
  pac-ret coverage: 866 of 1113 functions sign the return address
```

A function counts as signed when its span contains PACIASP/PACIBSP or
the register-form `pacia`/`pacib x30, sp`. The ratio is a fingerprint,
not a target: leaf functions never spill the return address and
legitimately never sign, so Apple's fully signed arm64e binaries sit
around 78-85% (zsh 866/1113, ssh 912/1073, sshd 360/430) with the
remainder leaves -- the `-a pac` audit separately confirms zero
*unsigned spills* there, which is the claim that matters. The
signature of never opting in looks entirely different: Homebrew's
plain-arm64 libcapstone reads `0 of 1441`. A stripped ELF binary's
exports alone are no denominator -- they read `2 of 2` in Fedora 45's
libxul, whose FDEs give `214019 of 332957`. The line is omitted when no
boundary information exists (Go binaries carry neither structure).

FDEs stand in for functions only where they cover the code, so a
stripped ELF binary's census says how much of it their ranges reach:

```
  function boundaries: the FDEs of .eh_frame, covering 96.7% of the code
```

Compiled C, C++ and Rust carry unwind information for nearly every
function. A build without it leaves a sample nobody chose, and below a
fifth of the code (`ARMLINT_FDE_MIN_COVERAGE`) the line says so in
place of every per-function line. Fedora 45 and Ubuntu 26.10 split
wide. Go programs, whose own code has no FDEs, and both distributions'
Chromium cover 0.0-5.2%: the Ubuntu snap keeps 782 FDEs in 52.7M
instructions, and would otherwise read "573 of 782 functions sign the
return address". Every other binary covers 36% or more, nearly all
over 90%; the lowest is libffi, whose trampoline table has no CFI.
Without `.eh_frame` the exports alone would be the denominator, and
there are no per-function lines either.

The same functions give the rest of the hardening fingerprint, each
line read from the functions' words alone. Ubuntu 26.10's xfs.ko:

```
  pac-ret coverage: 3716 of 4800 functions sign the return address
  frame records: 3260 of 4800 functions set x29 from sp, 3246 of the 3702 that make calls
  stack protector: 1119 of 4800 functions call __stack_chk_fail, 1119 behind GCC's canary test and 0 behind clang's
  shadow call stack: 3526 of 4800 functions push the return address onto it
```

* A function keeps a frame record when one of its first eight
  instructions sets x29 from sp: `mov x29, sp`, or the `add` or `sub`
  of an immediate (Go's prologue writes `sub x29, sp, #8`). A leaf
  often keeps none even under `-fno-omit-frame-pointer`, so the share
  among the functions that make calls is the one to read. Fedora 45's
  libavcodec keeps frame records in 4375 of the 4740 functions that
  call, and Ubuntu 26.10's in 2 of 5896: ffmpeg's configure appends
  its own `-fomit-frame-pointer` after the flags Ubuntu passes.
* The stack-protector line counts the functions that call
  `__stack_chk_fail`, found the way the call reaches it: the PLT entry
  whose GOT slot a JUMP_SLOT relocation binds to it, a Mach-O
  `__stubs` entry the indirect symbol table names, a definition in
  the binary itself, or in an object the branch a relocation binds to
  it. Each PLT entry is decoded from its own ADRP and LDR of the GOT
  slot: objdump's `@plt` labels assume one entry size and name the
  wrong import on a BTI-padded PLT. Each function is then attributed
  to the test that guards its call: GCC's `subs; mov xN, #0` before a
  `b.ne` to the call (or a `b.eq` over it), or clang's `cmp` before a
  `b.ne`. That tells the compilers apart in a binary whose `.comment`
  is stripped, as Fedora's and Ubuntu's are. Fedora's GCC-built
  libxul reads 94422 GCC tests and 1 clang test, and Mozilla's
  clang-built one 93298 clang tests. Fedora's cc1 reads `0 of 58156`,
  because gcc.spec drops `-fstack-protector-strong`; Ubuntu's reads
  `10305 of 52867`. The line is left out when the routine cannot be
  resolved (a stripped static binary), since a 0 there would be a
  guess.
* The shadow-call-stack line counts the prologues that push the return
  address with `str x30, [x18], #8`. It prints only when one does,
  which outside a kernel or Android means never.

## Register census (`-r`, `--registers`)

`armlint -r` replaces the lint scan with a census of registers: which
architectural registers the code names, in what role and at what
width. It is x86lint's and riscvlint's `-r` with the axis AArch64 has.
x86-64 and RISC-V's compressed forms charge bytes for a register's
number; A64 names every general register with the same five bits, so
no register costs more to encode than another. What a register costs
here is set by the procedure call standard: a function that writes
x19-x28 or the low halves of v8-v15 must save and restore them, x18
belongs to the platform, and any veneer may overwrite x16 and x17. The
census therefore groups the registers by their class in the standard
and counts the loads and stores of the callee-saved ones through sp.
It covers the bytes the lint scan would, and combines with `-i`.

```console
$ ./armlint -r /usr/bin/python3.13      # Debian 13, GCC
register census: 806194 instructions, 0 undecodable words skipped
  general-purpose registers: instructions naming each, and its references by role and by width
    reg           insns  share    operand      base     index          w         x
    x0           261510  32.4%     265489     31381      2200      67871    231199
    x1           141692  17.6%     153680     12227      1407      37898    129416
    ...
    x18             428   0.1%        524         4         1        307       222
    x19           86460  10.7%      56709     32163       523       3822     85573
    ...
    x29 (fp)      20220   2.5%      20220         0         0          0     20220
    x30 (lr)      14334   1.8%      14354         0         0         84     14270
    sp            97747  12.1%      14883     84063         0          0     98946
    zr             6652   0.8%       7453         0         0       1589      5864
  by class in the procedure call standard: instructions naming at least one
    x0-x7        486617  60.4%  arguments and results
    x8             4581   0.6%  indirect result location
    x9-x15        11852   1.5%  temporaries
    x16-x17        1824   0.2%  veneer scratch
    x18             428   0.1%  platform register
    x19-x28      268805  33.3%  callee-saved
  implicit x30: 57907 calls write it and 8340 returns read it without showing it
  x19-x28 through sp: 23307 stored by 13417 instructions and 59647 loaded by 33272 (5.8% of instructions)
  FP/SIMD registers: 19844 references in 12669 instructions (1.6%)
    reg           insns  share          b         h         s         d       q/v
    v0-v7          3204   0.4%          0         0        41      3100       747  arguments and results
    v8-v15         2482   0.3%          1         0        91      3114       149  callee-saved (low 64 bits)
    v16-v31        8670   1.1%         21         0       337      3769      8474  temporaries
  d8-d15 through sp: 430 stored by 280 instructions and 876 loaded by 550
```

References are counted per operand, so `add x0, x0, x1` names x0
twice, and `insns` counts each instruction once. An `operand` is a
register the disassembly shows, `base` and `index` are the address
registers of a memory operand, and `w` and `x` say at which width each
reference was made. The class rows count an instruction once for each
class it names, so they sum to more than the total.

The table is read from Capstone's operand model, because the question
is what the disassembly names. An alias that hides the zero register
does not name it: `cmp x0, x1` and `mov x0, x1` count nothing for
`zr`. The one thing the model leaves out, the x30 that `bl` and `blr`
write and `ret` reads without showing it, is counted on its own line
by raw decode rather than folded into x30's row.

**x19-x28 through sp** is the cost line. It counts the `str`, `ldr`,
`stp` and `ldp` of a 64-bit callee-saved register whose base is sp,
and the registers they move, with **d8-d15 through sp** the same for
the FP registers. These are the prologue saves and epilogue restores,
plus any spill of a value that lives in such a register. Loads
outnumber stores because a function saves once and restores at every
exit.

`-v` adds a row for each FP/SIMD register and the first three
addresses that name x18.

Six binaries from Raspberry Pi OS (Debian 13), measured on a
Raspberry Pi 5 on 2026-12-21:

| Binary | Instructions | x0-x7 | x8 | x9-x15 | x19-x28 | x18 | x19-x28 through sp |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| libxul.so | 29,248,815 | 28.0% | 26.4% | 19.5% | 28.7% | 69,223 | 4.5% |
| libLLVM.so.19.1 | 13,666,274 | 28.8% | 26.1% | 22.3% | 30.3% | 28,820 | 4.3% |
| python3.13 | 806,194 | 60.4% | 0.6% | 1.5% | 33.3% | 428 | 5.8% |
| libcrypto.so.3 | 714,242 | 53.9% | 1.1% | 3.5% | 27.1% | 1,475 | 6.0% |
| libc.so.6 | 300,916 | 57.5% | 1.2% | 3.2% | 29.9% | 643 | 5.1% |
| libx264.so.164 | 279,193 | 66.9% | 2.7% | 10.5% | 29.1% | 1,737 | 2.7% |

* **The compiler shows in the caller-saved rows.** libxul and libLLVM
  are built with Clang, which takes its scratch registers from x8
  upward: x8 is in 26% of their instructions and x9-x15 in about 20%.
  The GCC-built binaries allocate from x0 and name x8-x15 in under 5%,
  libx264's hand-written assembly aside.
* **About three in ten instructions name a callee-saved register**
  whichever compiler built the code, and 4.3% to 6.0% of all
  instructions store or reload one through sp. libx264 is at 2.7%.
* **Every binary names x18.** Linux leaves it to the compiler as an
  ordinary temporary, so this is correct there; the same code could
  not run where the platform reserves it (Darwin, Windows, Android's
  shadow call stack).
* **libcrypto names x16 and x17 in 3.4% of its instructions**, against
  0.2% to 1.0% elsewhere: its hand-written assembly uses them as
  temporaries.

Limitations:

* The census decodes every word of the range. Where the scan is not
  restricted to function symbols (a stripped ELF, a Mach-O, a JIT
  dump), data in the code section is tallied as whatever it decodes
  to.
* Under `-i` the ISA census also counts the words outside the function
  symbols that a branch reaches; the register census does not.
* Built against Capstone 6, a vector-arrangement operand is reported
  as its Q view, so `q/v` holds both spellings under either version.
* A store through sp of a callee-saved register is not proven to be a
  prologue save.

## Offset census (`-o`, `--offsets`)

`armlint -o` replaces the lint scan with a census of offsets: which
addressing form each load and store uses, and the field offsets that no
form carries, so that an instruction had to form them first. It sweeps
the same words as `-i` and `-r`, combines with them (`-i -r -o` prints
all three) and with `-f`.

```console
$ ./armlint -o librustc_driver.dylib
offset census: 25974168 instructions, 6971 undecodable words skipped
  memory operands: 7870950; no offset 1194530, scaled immediate 3882133, unscaled immediate 635620, pair immediate 1657586, pre- or post-indexed 288751, register index 212330, literal 0
    based on sp or x29: 3768286
  offsets formed outside the access: 26309 sites carrying 3972 distinct values, formed by 29743 instructions (0.11% of the instructions swept)
    by what the immediate misses: below -256 338, not a multiple of the access size 6922, past the scaled immediate 17308, 16 MiB and above 25, past a pair's reach 1716
    by how it was formed: ADD or SUB of an immediate 18061, a constant in a register 8248
    an earlier base still in a register reaches: 5901 of them
  from sp or x29, not in the table: 44999 sites formed by 29284 instructions
  within the access's own immediate: 79903 sites
  most sites at one offset; the 20 most frequent values carry 53.48% of the sites:
        sites  value
         3544  0x1e2c8
         2912  0x1dec0
         1889  0x7a3e8
         1644  0x1e2d8
          496  0xdc60
    ...
    (3952 more distinct values)
```

x86 pays for a field's distance in displacement bytes, which is what
x86lint's `-o` counts; A64 pays in instructions. A load or store
carries an unsigned twelve-bit offset scaled by the access size (up to
32,760 for a 64-bit access), or a signed nine-bit one unscaled (-256 to
255), and a pair a signed seven-bit one scaled (-512 to 504 for a pair
of 64-bit registers). A field outside those costs an `add` of its high
part, or a `mov` of the whole offset into an index register, at every
place it is read. That is a property of the structure's layout, and a
layout change recovers it. The table above is rustc 1.97.1: four
offsets carry 38% of its sites, `0x1e2c8` read as `mov w28, #0xe2c8;
movk w28, #0x1, lsl #16; ldr x8, [x27, x28]`.

The first two lines count every load and store with a general memory
operand by the form it uses. `no offset` is `[xN]` in whichever
encoding. Exclusive, atomic, tagging and SIMD structure accesses take
no offset at all and are not memory operands here; a prefetch counts
as a load.

The rest follows registers through each extended block. A register
holds *a root plus a known offset* after an `add` or `sub` of an
immediate to another register, or of a register that holds a
constant; chains accumulate. An access through such a register, or
through a constant index, reaches a total offset from the root, and it
is a site when that total does not fit the access's own immediate:

* **by what the immediate misses**: under -256; inside the scaled
  form's reach but not a multiple of the access size (a packed or
  byte-offset field); past the scaled form, which one `add` of a
  shifted immediate covers up to 16 MiB; beyond that; or outside a
  pair's much shorter reach, which a compiler pays for to keep the
  pair.
* **formed by N instructions**: the `add`, `sub` and move-wide
  instructions behind the sites, each counted once however many
  accesses it serves.
* **an earlier base still in a register reaches**: the sites whose
  base was formed while another register held a base on the same root
  that reaches the offset, or was formed over one in the same
  register. The second instruction was not needed.
* **from sp or x29**: the same for frame slots, which are a large
  frame's cost and not a structure's, kept out of the table.
* **within the access's own immediate**: totals the access could have
  carried itself. Most are an address that is also used elsewhere; the
  ones that are not are the lint scan's folds.

A block ends at a branch target, an unconditional branch or a return; a
conditional branch does not end it, and a call ends only what it
clobbers, x0 to x18 and x30. A register written, or whose root is
written, is forgotten. `-v` adds each listed value's first three sites.

On a JIT dump the table is the JIT's own runtime structures.
SpiderMonkey's Wasm tier over JetStream 3 forms 842,073 offsets with
941,474 instructions, 2.97% of what it emits. Three offsets from x23,
its instance register, `0x4a260` to `0x4a278`, are 97,479 of them,
each access behind its own `add x16, x23, #0x4a, lsl #12`; 291,287
sites form a base that an earlier one still reaches. Its Baseline tier
pays 4.24%, spread over 577,766 distinct offsets with no value above
83 sites, mostly `add x16, x9, #N, lsl #12; ldr x9, [x16, #M]` on a
pointer loaded just before. Ion pays 0.06%.

Known limits:

* The sweep is linear, so a block entered only through an indirect
  branch is not seen to start, and a root written on another path is
  not seen to change.
* A register advanced in place (`add x0, x0, #imm`) is taken for a
  stride and not for a field offset, unless it already holds a tracked
  base.
* Addresses built on ADR or ADRP are globals and are left out; in a
  relocatable object their low twelve bits read as 0.
* A chain's instructions may be counted twice when both the
  intermediate base and the final one are used for a site.
* x29 is taken for the frame pointer; code that uses it as a general
  register has those accesses counted as frame slots.

## Extension audit (`-z`, `--extensions`)

A 32-bit write zeroes bits 63:32 of its register; a 64-bit write
promises nothing about them. A JIT instruction selector that drops a
zero-extension because it believes a producer left the upper half
clear -- and is wrong, as with a 64-bit `fcvtzs` truncating a double --
leaves an index whose bounds check, made at 32 bits, never saw the
bits a 64-bit address uses. Nothing in the machine code says which
width a value "is", so `armlint -z` infers it from the readers and
reports the definitions whose readers disagree. It is x86lint's `-z`
with one kind added, and it replaces the lint scan.

| Kind | The definition | Its readers |
| --- | --- | --- |
| `checked` | a 64-bit write | compared for order as 32 bits and then used as a 64-bit address index, with no 64-bit compare of it anywhere |
| `index` | a 64-bit write | read as 32 bits and as a 64-bit address index |
| `base` | a 64-bit write | read as 32 bits and as a 64-bit address base |
| `arith` | a 64-bit write | read as 32 bits and as another 64-bit operand |
| `signed` | a 32-bit write | sign-extended by one reader (`sxtw`, an `sxtw` operand, `smull`) and used by another as the base or index of a 64-bit address, which takes it zero-extended |

A 32-bit read is a W operand, a `uxtw` or `sxtw` operand, a bitfield
extract of the low half, or a 32-bit store. The `signed` kind is the
one x86lint does not have: the two readers differ once bit 31 is set.
Only `checked` findings set the exit status.

```console
$ ./armlint -z -v t.o
extension audit: 5 instructions, 0 undecodable words skipped
  definitions tracked: 1 64-bit, 1 32-bit
  checked        1  64-bit write compared as 32 bits and used as a 64-bit address index
                   1  from fcvtzs
  index          0  64-bit write read as 32 bits and as a 64-bit address index
  base           0  64-bit write read as 32 bits and as a 64-bit address base
  arith          0  64-bit write read as 32 bits and as a 64-bit operand
  signed         0  32-bit write read sign-extended and as a 64-bit address
  checked  def 0 fcvtzs   r32 0x4 cmp    r64 0xc ldr    f+0
```

Each kind lists the producers behind most of it, and `-v` lists every
finding: the definition, its first 32-bit (or sign-extending) read and
its first 64-bit read of the kind, each by address and a coarse
mnemonic, and the function and offset of the definition.

Unlike the lint scan this is a heuristic with false positives.

* Definitions flow through each function's control-flow graph: direct
  branches and fall-through. A BTI landing pad, an `adr` target and
  anything no direct edge reaches start unknown.
* A definition travels through 64-bit register copies, `csel`, and
  spills to and reloads from sp- and x29-based slots, pushes and pops
  included. A reload of a slot the scan lost is unknown, not a new
  definition.
* Paths meet by "may": a 64-bit definition on any path wins, because
  the bug is a phi of a zero-extended value and a 64-bit truncation.
* Values whose upper half is a function of the lower are not
  definitions: `sxtw`, the signed loads, a bitfield extract or `ubfiz`
  of 32 bits or fewer, `and` with a mask below 2^32, a constant, and a
  small constant step, a shift or a mask of one of those.
* A 32-bit result that cannot have bit 31 set is the same under
  either extension, and is no definition for the `signed` kind: `and`
  with a mask below 2^31, `lsr`, `ubfx`, a byte or halfword load.
* A64 cannot always put a base and an index in one memory operand, so
  an address formed by `add` or a shift counts as an address for what
  it was formed from.
* `checked` follows the paths: the 32-bit compare must reach the
  index use, through a copy, a spill and reload, or an address formed
  from the value. An index use that comes first is an `index` finding.
* A 32-bit compare makes a finding `checked` only when the first
  reader of its flags is an ordered condition. One read by `eq` or
  `ne` tests for a sentinel or a type and bounds nothing.
* A 64-bit compare of the value is a range check that saw the upper
  half, and makes a `checked` finding an `index` one. A compare of the
  sign-extended value against a bound proves bit 31 clear and
  withdraws a `signed` finding: `cmp x2, w0, sxtw`, or `sxtw x5, w0`
  and then an ordered `cmp x5, x9`, which is V8's typed-array bounds
  check. So does a 32-bit compare read by an unsigned condition, the
  check the address use relies on.
* A call forgets every register; under `-m aapcs64`, those the
  standard does not preserve.
* In a JIT dump (`-m v8`, `-m spidermonkey`) a callee is taken not
  to return when one `bl` to it is followed by another `bl` or by no
  instruction, and none is followed by code only it can reach: the
  rows of trap and deoptimization exits after the code. Control that
  fell through one would carry its path's frame slots into the
  out-of-line code emitted next, and from there back into the
  function.
* Under `-m v8`, `orr`/`add` of the cage base in x28 is an extension,
  a 32-bit store says nothing about the width of what it stores (every
  tagged field is stored that way), and a call that follows a push
  forgets the sp slots, since the callee pops its arguments.

What it is good for is a before/after diff of a code generator change.
On V8 (JetStream 3 on a Cortex-X925, 2026-12-18, the sampled code
objects of a `--perf-prof` dump through `tools/perfjit2elf.py`):

```console
$ ./armlint -m v8 -z jit.elf | grep -v ' from '
extension audit: 9873484 instructions, 341612 undecodable words skipped
  definitions tracked: 1159639 64-bit, 1301547 32-bit
  checked        0  64-bit write compared as 32 bits and used as a 64-bit address index
  index         50  64-bit write read as 32 bits and as a 64-bit address index
  base       10531  64-bit write read as 32 bits and as a 64-bit address base
  arith       3780  64-bit write read as 32 bits and as a 64-bit operand
  signed        14  32-bit write read sign-extended and as a 64-bit address
```

Rewriting every `mov wD, wS` in that dump as `mov xD, xS` -- what a
selector that elided each explicit zero-extension would emit -- changes
49,104 instructions and adds 55 `index` findings (29 from `fcvtzs`, 13
from `smull`, which the report names `smaddl`, and 13 from `add`) and
330 `arith` ones. At the other sites the audit says nothing: where the
source is a 32-bit write the elision is correct, and where the scan
had lost the source it cannot tell. `checked` stays at 0: V8
bounds-checks these indices with a 64-bit compare, which a wrong upper
half fails.

The absolute counts are noisier than the diff:

* **`base` and `arith` are mostly tagged values.** With pointer
  compression a tagged value is compared and Smi-untagged at 32 bits
  and dereferenced at 64, by design.
* **`checked` is empty on that dump and 2 on a full one** (JetStream
  3 on a Raspberry Pi 5, 34M instructions, V8 16.2), both in one Wasm
  function and neither confirmed as a missing extension. Before the
  compare had to reach the index use, and before the trap rows ended
  their paths, the two dumps reported 3 and 9, every one that was
  read a frame slot the allocator had reused.
* **Most `signed` findings are dead paths of a generic lowering.**
  TurboFan loads a field whose representation is Smi at 32 bits, with
  no decompression, and converts it to an array index with a sequence
  that handles a Smi, a HeapNumber and a string
  (`CheckedTaggedToArrayIndex`). The last two dereference the
  undecompressed value, on a path the field's representation rules
  out. The machine code does not say so, and a compressed pointer
  dereferenced without the cage base is what a real bug would look
  like, so the audit reports them: 20 of the 27 in the full dump.
* **Compiled C and C++ report the counters a compiler widened** to 64
  bits and compares as the `int` they were declared. Debian 13's
  binaries on a Raspberry Pi 5:

| Binary | Instructions | `checked` | `index` | `base` | `arith` | `signed` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| libc.so.6 | 293,425 | 10 | 45 | 59 | 358 | 0 |
| libcrypto.so.3 | 693,387 | 16 | 17 | 24 | 465 | 1 |
| python3.13 | 805,366 | 19 | 36 | 188 | 867 | 0 |
| libLLVM.so.19.1 | 13,666,260 | 116 | 696 | 5,801 | 19,390 | 21 |
| libxul.so | 29,248,757 | 341 | 4,453 | 9,824 | 25,571 | 39 |
| chromium | 43,674,098 | 102 | 8,917 | 42,805 | 89,537 | 83 |

Limitations:

* Indirect branches have no edges: a jump table's cases start unknown.
* One definition reaches a register at a join. Where two 64-bit
  definitions meet, the reads are charged to the earlier one.
* A function over 256 KB, or a range with no symbols, is cut into
  pieces of that size, each its own graph.
* 32-bit spills are not followed: `str w0, [sp, #8]` then
  `ldr w0, [sp, #8]` is a new 32-bit definition.
* The audit has not been run on a SpiderMonkey dump, which boxes
  values in 64 bits and will need its own exemptions, nor built
  against Capstone 6.
* It combines with `-i` and `-r` and not with `--json`.

## Audits (`-a`, `--enable`)

`-a <audit>` (`--enable <audit>`) enables opt-in informational checks
whose findings are review items rather than missed folds; `pac` audits
the binary against the arm64e-style full pointer-authentication
contract (return addresses spilled unsigned, unauthenticated
`br`/`blr`, and zero-discriminator `braaz`/`blraaz` -- authenticated,
but against a modifier of zero, so any same-key zero-discriminator
pointer in the process substitutes). Audit findings are review items
on a ladder: the raw-`br` check recognizes and auto-dismisses the
clang jump-table idiom, so what remains is BLRs, linker veneers, and
genuinely unclassified branches; the zero-discriminator rung marks
where the C-ABI IA+0 signing floor could upgrade to `__ptrauth`-style
diversified `braa`/`blraa`. The PAC audit arms automatically on arm64e
slices (whose ABI already assumes full signing), so macOS system
binaries surface their worklist with no flag; a plain arm64 slice
never opted in, so it stays silent unless you pass `-a pac`
explicitly. `imm` audits every materialized constant against its
consumer's immediate encoding and tallies the misses by value, so the
constants worth renumbering surface; see [Immediate-misfit audit
(`-a imm`)](#immediate-misfit-audit--a-imm---enable-imm) below. `const`
is its twin for the constants that encode: every materialized constant
whose consumer could have taken it as an immediate, counted whether or
not the constant's register dies and tallied by value, so a compiler
that materializes what it could have encoded surfaces as its constants;
see [Constant audit (`-a const`)](#constant-audit--a-const---enable-const).
`correctness` is different in kind: its findings say the code is
suspected wrong, where every other finding says it is longer or slower
than it need be. It holds six checks. One is the loads, stores and
store-exclusives that are UNPREDICTABLE because two of their register
fields name one register (`ldr x0, [x0], #8`), which one core runs and
another traps on; see [UNPREDICTABLE register
overlap](analyses.md#unpredictable-register-overlap--a-correctness).
With it goes an SVE `movprfx` before an instruction it cannot prefix,
UNPREDICTABLE likewise; see [MOVPRFX before an instruction it cannot
prefix](analyses.md#movprfx-before-an-instruction-it-cannot-prefix--a-correctness).
Another is a read of something the call before it does not preserve:
the condition flags after any call, and with `-m aapcs64` a scratch
register or the upper half of `v8`-`v15` after an indirect one; see
[read of what a call left
undefined](analyses.md#read-of-what-a-call-left-undefined--a-correctness).
The third is a load-exclusive and store-exclusive that break the
pairing rules: a memory access or a call between the two, a store of
another size or to another address than the load, or a store with no
load before it; see [exclusive pair broken or
mismatched](analyses.md#exclusive-pair-broken-or-mismatched--a-correctness).
The fourth follows each function from its entry to its returns and
reports a return that leaves the stack pointer moved or a saved
callee-saved register unrestored (both with `-m aapcs64`), one through
a signed return address that was not authenticated or was
authenticated at another stack pointer, and any instruction that moves
the stack pointer off 16-byte alignment; see [frame not as the caller
left it](analyses.md#frame-not-as-the-caller-left-it--a-correctness).
The fifth reads the `.eh_frame` of a linked ELF binary and reports a
call at which the unwind table has the frame, the saved return
address, a saved callee-saved register or the signing somewhere other
than the code does; see [unwind
information that does not match the
code](analyses.md#unwind-information-that-does-not-match-the-code--a-correctness).
`fusion` reports a `cmp`, `cmn` or `tst` that one to three
instructions keep from the `b.cond` reading it, or a 32-bit `cmp` from its
`csel` or `cset`, where none of them touches the flags or writes what
the compare reads. Cores that fuse the pair into one operation need
the two adjacent, so the advice is a reordering and its worth depends
on the core; see [compare split from its conditional branch or
select](analyses.md#compare-split-from-its-conditional-branch-or-select--a-fusion).
`-t CORE` names the core, and the audit then drops the finding that
core does not reward.
`shrinkwrap` reports a return that some path reaches having saved
callee-saved registers and used none of them: the saves belong after
the branch that takes that path. It reuses the frame model of the
correctness audit and, like `fusion`, says nothing about how often
the path runs; see [callee-saved registers saved on a path that uses
none](analyses.md#callee-saved-registers-saved-on-a-path-that-uses-none--a-shrinkwrap).
`align` reports an `stp` of two X registers through SP at an offset
of 8 modulo 16, which lies across a 16-byte boundary. A core that
splits the store there runs two `str` faster, at the cost of an
instruction, and `-t CORE` drops the finding for a core that does
not; see [STP across a 16-byte boundary of the
stack](analyses.md#stp-across-a-16-byte-boundary-of-the-stack--a-align).

### The cores `-t` names

`-t CORE` (`--tune CORE`) says which core the code is tuned for,
spelled as `-mcpu` spells it. It changes only the audits whose advice
is worth something on some cores and nothing on others, and it only
removes findings: without it, or with `-t generic`, they report for
any core that could gain. The last `-t` on the command line wins.

| `-t` | `cmp`/`cmn`/`tst` + `b.cond` | 32-bit `cmp` + `csel`/`cset` | `stp` across a boundary |
| --- | --- | --- | --- |
| `generic` | reported | reported | reported |
| `cortex-a520` | - | - | reported, and not folded into |
| `cortex-a720` | reported | reported | - |
| `cortex-a725` | reported | reported | - |
| `cortex-x925` | reported | - | - |
| `neoverse-v3ae` | reported | reported | - |
| `apple-m1` | reported | - | - |
| `emag` | - | - | - |

The first two columns are the findings of `-a fusion` and the third
that of `-a align`. On the one core that runs such an `stp` slower
than two `str`, the Cortex-A520, `-t` also keeps the [`ldr`/`str`
fold](analyses.md#adjacent-ldrstr-foldable-into-ldpstp) from
proposing one: that is the only finding outside the audits it
removes.

Each row is what [`tools/ubench`](tools.md#microbenchmarks) measured
on that core, the adjacent pair against the split one, and not what
the vendor's optimization guide or a compiler's tuning table says of
it. The two disagree in places: Arm's guide for the Cortex-X925 lists
`CMP + CSEL`, and LLVM enables that fusion for Apple's cores, where
the timing shows no gain. A core is added to the table once it has
been timed, so the ones missing are unmeasured, not known to differ.

## Immediate-misfit audit (`-a imm`, `--enable imm`)

`armlint -a imm` adds an audit to the lint scan that is the complement
of the `mov` folds. Those report a `movz`/`movn`/`movk` chain whose
consumer could have taken the value as an immediate; the audit reports
the chain whose consumer has an immediate form the value *misses*:
`movz x16, #0x100, lsl #16 ; cmp x0, x16`, where `0x1000000` is one
step past the largest `cmp` immediate. Four consumer classes are
checked, each against its own encoding: `add`/`sub`/`adds`/`subs` and
`cmp`/`cmn` (a 12-bit immediate, optionally shifted by 12, in either
sign -- `cmp x0, #-5` is `cmn x0, #5`), the logical ops
`and`/`orr`/`eor`/`ands`/`tst` (a bitmask immediate; the complement for
`bic`/`orn`/`eon`/`bics`), `ccmp`/`ccmn` (a 5-bit immediate, `ccmn`
covering `-1..-32`), and a register-offset `ldr`/`str` indexed by the
constant (the scaled 12-bit or the unscaled signed 9-bit offset). The
consumer must follow the chain directly, the operand rules are the
folds' own (the constant in an immediate-capable slot, the other
operand neither the zero register nor the constant's), zero and
all-ones are skipped, and the chain and the consumer may differ in
width where the value survives the change (a W consumer reads the low
half of an X chain, a W chain zero-extends into an X consumer).

Nothing at the site can be rewritten -- the chain is already the
cheapest spelling of that value -- so the finding is informational,
like the PAC audit's, and the review item is the constant itself.
The exception is a plain `add` or `sub` of a constant below 2^24,
which needs no register at all: when the constant's register dies,
the [two-immediate fold](analyses.md#mov--addsub-foldable-to-two-immediate-addsubs)
reports the site too, and the audit still lists the value, since
renumbering it saves one more instruction. A value the code's author
chose (an object-size limit, a sentinel, the bit assignment of a
flags field) that lands one step outside the encoding costs a
materialization and a register operand at every use,
and choosing it one step differently turns every site into the
immediate form. The audit therefore needs no liveness proof -- a
constant hoisted into a live register amortizes its materialization,
but each use still pays for the register operand the immediate form
would not need -- and each finding names what would have encoded. The
summary tallies the audit by value, most frequent first, so the
constants worth renumbering sort to the top:

```console
$ ./armlint -a imm libxul.so
Optimization opportunities by type:
   80391  MOV + ADD/SUB/CMP: constant has no add/sub immediate form (imm audit)
   ...
   10279  MOV + AND/ORR/EOR/TST: constant is not a bitmask immediate (imm audit)
   ...
    6364  MOV + CCMP/CCMN: constant is outside imm5 (imm audit)
   ...
    1228  MOV + register-offset LDR/STR: constant has no immediate-offset form (imm audit)
   ...

Immediate misfits by value (-a imm), within one step of an immediate form:
    2707  bitmask imm    w  #0x50         nearest bitmask immediates 0x10 and 0x40 (1 bit away)
    2501  add/sub imm12  w  #0x270f       nearest add/sub immediates 0x2000 and 0x3000
    1489  bitmask imm    x  #0xfffb000000000000 nearest bitmask immediate 0xffff000000000000 (1 bit away)
    1000  add/sub imm12  x  #0x15f90      nearest add/sub immediates 0x15000 and 0x16000
    ...
     159  ldr/str offset b  #0x10d9       immediate offsets cover -256..255 unscaled, 0..4095 x size scaled
    ...
  (7309 more distinct values)

Immediate misfits by value (-a imm), beyond one step (informational):
   11978  add/sub imm12  x  #0x8000000000000000 largest add/sub immediate is 0xfff000
    5738  add/sub imm12  x  #0x7ffffffffffffffd largest add/sub immediate is 0xfff000
    ...
  (7906 more distinct values)

135936 optimization opportunities in 28583984 instructions
```

Each row is a count of sites, the consumer class, a width letter (the
consumer's register width, `w` or `x`; for a load or store its access
size, `b`/`h`/`w`/`x`), the constant (a load/store misfit is tallied
as its byte offset), and a hint naming what would have encoded: the two
nearest 4 KiB multiples, the bitmask immediates fewest bit flips away,
the `imm5` or offset range. A bitmask hint sometimes adds a widened
mask -- `0xdf`, the byte with its ASCII case bit clear, is not a
bitmask immediate but `0xffffffdf` is, and the two agree on any operand
whose bits above the mask are known clear -- which is a compiler's fix
(known bits) rather than a renumbering. Each table prints its top 40
rows and counts the rest.

Two tables, because a real corpus is dominated by constants no
renumbering reaches. The first holds the constants within one step of
an encodable neighbour: an add/sub magnitude up to `0x1000000`, so a
4 KiB multiple lies within 4 KiB of it; a bitmask at most two bit
flips away; a `ccmp` magnitude up to 63; a load/store byte offset
within twice the scaled range of its access size, or the 256 bytes
below the unscaled range. That table is the renumbering worklist, and
its rows have owners: in the Firefox libxul.so above, `0x50` under
`tst` is `JS::shadow::Zone::GCState` with Sweep = 4 and Compact = 6,
a two-bit mask one flip from contiguous; `0x270f` is `nsAtom`'s
`kAtomGCThreshold = 10000`, tested as `++count >= 10000` and so
compared against 9999, where 8193 would encode; the byte loads at
`0x10d9` are `Document` bit-field bytes just past the 4 KiB byte-load
range. The second table holds everything beyond reach, whose whole
magnitude is the point: `INT64_MIN` under `cmp` (the niche rustc
gives the dataless variants of a `Vec`- or `String`-carrying enum,
plus Gecko's `TimeDuration` sentinel), the JS::Value tags, the words
of the interface IDs every `QueryInterface` compares.

To find the sites of one value, `-v` prints each finding as
`MOV + ADD/SUB/CMP: ... at offset: 0x... <function+0x...>: -> #0x270f;
nearest ...`, so a grep for the constant lists them with their
containing functions, which point at the definition to change. The
findings count toward the total and the non-zero exit status like any
other, so a test suite that gates on a clean run should not pass
`-a imm`; the worklist is for reading.
[analyses.md](analyses.md#immediate-misfit-audit--a-imm) walks the
rules and two corpora in full: this libxul.so run and V8's JetStream 3
JIT output (`-m v8 -a imm` on a `tools/v8dump2elf.py` dump), where
the table opened with a 16 MiB reservation bound one step past
`0xfff000` at 92,109 sites, since fixed in V8 by comparing against the
largest encodable bound.

## Constant audit (`-a const`, `--enable const`)

`armlint -a const` is the misfit audit's twin for the constants that
encode: a `movz`/`movn`/`movk` chain whose consumer has an immediate
form the value *fits* -- `movz w8, #0 ; cmp w6, w8`, where `cmp w6, #0`
(or `cbz w6`) was available. The same four consumer classes, the same
operand rules and the same adjacency; what differs is the verdict. The
`mov` folds already report this shape, but only once the forward scan
proves the constant's register dead, because their rewrite deletes the
chain. In compiler output that proof fails for reasons unrelated to
the site -- a call ends the scan, a register allocator keeps the
constant live for a second use -- and in a JIT that materializes every
constant input the shape is the rule, not the exception. The audit
needs no proof: the consumer's immediate form is a valid rewrite with
the chain kept, and the finding shows that form (`-> cmp w6, #0x0`; a
sign-crossed `cmn` for a negative whose magnitude encodes; `-> mov w9,
w10` for an add of zero; the scaled or unscaled offset form of a load
or store), so a site the fold proves is reported under both names. Its
count is the population an instruction-selection change reaches, and
the summary tallies it by value:

```console
$ ./armlint -m v8 -a const maglev.elf
Optimization opportunities by type:
   15840  MOV + ADD/SUB/CMP: constant has an add/sub immediate form (const audit)
   ...
      88  MOV + AND/ORR/EOR/TST: constant is a bitmask immediate (const audit)
   ...

Constants with an immediate form, by value (-a const):
    3808  add/sub imm12  w  #0x0          zero: the zero register, or cbz/cbnz under eq/ne
     965  add/sub imm12  w  #0x1          add/sub immediate
     482  add/sub imm12  w  #0xfffffffe   sign-crossed: #0x2 under the opposite add/sub (cmp/cmn)
     442  add/sub imm12  w  #0xffffffff   sign-crossed: #0x1 under the opposite add/sub (cmp/cmn)
     365  add/sub imm12  w  #0x2          add/sub immediate
     343  add/sub imm12  w  #0x3          add/sub immediate
     304  add/sub imm12  w  #0xb          add/sub immediate
    ...
  (1173 more distinct values)
```

Each row is a count of sites, the consumer class and width letter as in
the misfit tables, the constant as the consumer reads it (a load/store
as its byte offset), and the immediate form it had. That run is V8's
Maglev tier over JetStream 3 (74 benchmarks, 10.9M instructions,
`-m v8 -a const` on a `tools/v8dump2elf.py` dump): 15,928 sites, 14,486
of them `cmp` and 1,075 `cmn`, zero alone at 3,808. Maglev's compare,
branch and bounds-check nodes asked the register allocator for both
operands in registers, so every constant they compared against was
materialized first; with the constant taken as an immediate in the IR
instead (a pending V8 change,
`[maglev] Take the constant operand of int32 compares as an immediate`),
the same corpus reports 2,534 sites, zero at 1,181. Across the other
corpora the audit separates compilers from JITs: clang-24 (21.9M
instructions) has 4,167 sites, led by `movz x11, #0 ; cmp x10, x11`
throughout GlobalISel's match-table executor (1,566 zero compares) and
`movz w10, #0x1, lsl #16 ; orr w9, w9, w10` in
`AArch64AsmBackend::getFixupKind` (675); SpiderMonkey's Ion output
(16.5M) has 2,635, nearly all one `tst` of a single-bit flag in its
inline-cache stubs, the mask moved through a register
(`mov w1, #0x2 ; tst w0, w1`; 2,481); its Baseline output (35.8M) 321
small `cmp` constants; go 27; dyld 13; bash none.

What the audit leaves out, with the numbers from the Maglev corpus
above: a compare with the constant on the *left* (`movz w2, #0xe0 ;
cmp w2, w9`) has no immediate form for that instruction -- the rewrite
swaps the operands and commutes the condition of every flag reader,
which neither the audit nor the folds follow -- and that was the
larger half, 11,343 of 24,476 constant compares, every constant-index
bounds check among them; a constant built by the bitmask `mov` alias
(`orr Rd, zr, #imm`) is not a chain and is not seen (578 of 215,190
materialized-constant consumers); and a consumer in a shifted- or
extended-register form (`add x3, x1, x2, lsl #2`) is outside all four
classes. Like `-a imm`, the findings count toward the total and the
exit status; the table is for reading.
[analyses.md](analyses.md#constant-audit--a-const) walks the rules.

## Duplicate code (`-d`, `--duplicates`)

`armlint -d` adds a report on which functions are copies of one
another, and on which findings are the same advice counted again in
each copy. A function is a span between the boundaries `-v` uses to
name functions: Mach-O `nlist` and `LC_FUNCTION_STARTS`, or the ELF
`.symtab` (`.dynsym` as a fallback), where a sized symbol ends at its
size. An executable section with no boundary inside it counts as one
function, which is how a JIT dump's code blobs arrive. Trailing NOP
and zero padding is not part of a function.

Each function is keyed twice:

* The **identical** key is the code as it executes. A branch, `adr`,
  `adrp` or literal load that reaches outside the function counts by
  the absolute address it resolves to. One that stays inside keeps its
  encoding, which is relative to the function. Two functions with the
  same identical key behave the same wherever they are loaded, so a
  linker's identical-code folding could keep just one.
* The **up to constants** key also masks the fields that tell
  instances of one piece of code apart:
  * `movz`/`movn`/`movk` immediates;
  * the words the function's own literal loads read (and V8 constant
    pools, under `-m v8`);
  * every target outside the function;
  * the low 12 bits an `add` or a load/store adds to an `adrp` page.

  This merges a template's or a generic's instances that differ only
  in what they call and address, and a JIT's copies of one stub that
  differ only in the pointers they embed. It also merges two stubs that
  differ only in a constant they guard. That is the intended reading
  of "duplicate code", but keep it in mind when reading the numbers.

```console
$ ./armlint -d librustc_driver.dylib
Optimization opportunities by type:
   ...

Duplicate code (-d): 174219 functions, 103924556 bytes
  identical: 36353 copies of 5900 functions, 4591292 bytes (4.4%)
  up to constants: 86331 copies of 11651 functions, 24890780 bytes (24.0%)
  how often each distinct function appears, up to constants: once 76237, 2-10 times 10101, 11-100 times 1484, more 66
  findings: 18673 of 96161 (19.4%) repeat an earlier copy's at the same offset
      7510 of  27595  ADD/SUB immediate chain foldable to one
      3086 of  16891  register already holds the recomputed value
      2028 of   6156  branch to the next instruction is a no-op
   ...

96161 optimization opportunities in 25974168 instructions
```

In scan order, the first function with a given key is the original
and the later ones are its copies. Percentages are of the bytes in
functions. The rustc above keeps 4.4% of its code in identical copies
that the linker did not fold; one example is 350 copies of a single
168-byte LLVM `DenseMap` lookup. A further fifth of its code is
generic and template instances that differ only in what they call and
address.

A finding **repeats** when an earlier copy of its function (up to
constants) has a finding of the same type at the same offset: the same
advice to whatever emitted the code, counted again. The by-type table,
the total and the exit status still count every finding. The
`findings` lines say how much of that count is repetition, overall and
by type. `-v` marks each repeated finding by appending ` [repeat]` to
its header line. `tools/v8_analyze_findings.py` and
`tools/jsc_analyze_findings.py` read that marker and add a repeats row
under their per-tier tables. `-v` also lists the most duplicated
functions. Here it is on SpiderMonkey's Octane code (a
`tools/smdump2elf.py` dump):

```console
$ ./armlint -d -v sm-octane.elf
...
  most duplicated up to constants, by bytes past the original:
      copies variants    bytes findings distinct  original
          86       86     3568     1118       13  <BL_f1e37185c0>
          86       86     3424     1290       15  <BL_f1e371c3b0>
         118      118      240      472        4  <ION_f1e3379700>
...
```

The columns:

* `variants`: how many distinct identical keys the copies have. 1 means
  every copy is the same function byte for byte.
* `findings`: the findings in all the copies together.
* `distinct`: how many of those findings are not repeats.

The first row above is 86 Baseline blocks of 3,568 bytes each. They
are the same code up to constants, and no two are byte-identical. Their
1,118 findings are 13 pieces of advice.

| corpus | functions | identical | up to constants | findings repeated |
| --- | ---: | ---: | ---: | ---: |
| librustc_driver | 174,219 | 4.4% | 24.0% | 19.4% |
| HotSpot, javac (every tier) | 24,739 | 4.6% | 10.9% | 24.9% |
| SpiderMonkey, Octane | 5,579 | 0.7% | 9.1% | 14.6% |
| V8, Octane | 2,534 | 0.9% | 1.7% | 0.6% |

Most of HotSpot's repeats (51,417 of 66,222) are in C1's per-method
stubs, every one of whose 86,790 findings is a "suboptimal MOVZ/MOVK
sequence". C2's own code is barely repeated: 382 of its 21,371
findings.

Limitations:

* Keys are 64-bit hashes plus the function's length, so a false merge
  is possible but improbable.
* In an unlinked object file every relocated word is masked, so
  functions that differ only in a relocated target key alike.
* A stripped ELF binary has boundaries from its FDEs and exports, so
  `-d` does not see code without unwind information (Go's, or
  assembly without CFI) as functions of its own.
* With `-s all`, every slice feeds one table. A function that both
  compilations contain counts as a copy, and its findings as repeats.
* The `adrp` page tracking is linear, not flow-sensitive.
* Pointers stored as data inside a blob, such as a JIT's absolute
  dispatch table, are not masked.

## Constant chains (`-c`, `--constants`)

`armlint -c` adds a report on the constants the code builds with
`movz`/`movn` + `movk` chains. A chain is a run of two or more of them
into one register at one width: the runs the "suboptimal MOVZ/MOVK
sequence" check judges. The [`-a imm` audit](#immediate-misfit-audit--a-imm---enable-imm)
reports a constant that just misses its consumer's immediate form, and
the [`-a const` audit](#constant-audit--a-const---enable-const) one that fits it but
was materialized anyway. This report is their complement: it counts
what every constant too wide for one instruction costs. Constants are
tallied by width and value,
so `w #0x1deb8` and `x #0x1deb8` are two values, and ranked by the
instructions spent on them.

Within a function, a chain that builds a value an earlier chain of the
same function already built is a **rebuild**. The functions are the
ones `-d` uses. A rebuild spends the instructions again instead of
keeping the value in a register. The usual causes are a call that
clobbered the register and a loop invariant that was not hoisted. Not
every rebuild is a miss: the two arms of an if/else both need their
build, and a rebuild after a call can be cheaper than a spill. The
rebuild counts bound what keeping the values could save; they do not
measure it.

```console
$ ./armlint -c librustc_driver.dylib
Optimization opportunities by type:
   ...

Constant chains (-c): 25981139 words, 174219 functions
  every chain: 73533 building 17385 distinct values, 208685 instructions (0.80%)
  rebuilds within a function: 22192 in 4922 functions, 59481 instructions (0.23%; 28.5% of chain instructions)
  how often a function builds a value it rebuilds: twice 5825, 3 times 1381, 4 times 676, 5 or more times 1220
  most instructions spent building one value:
    instructions   chains  value
           19792     4948  x #0xf1357aea2e62a9c5
            6180     1545  x #0xbf58476d1ce4e5b9
            3774     1887  w #0x7a3e8
            3302     1651  w #0x1deb8
   ...
    (17365 more distinct values)
  most instructions spent rebuilding one value within a function:
    instructions rebuilds functions  value
            6616     1654       826  x #0xf1357aea2e62a9c5
            1952      976       246  w #0x1deb8
   ...
    (3323 more distinct values)

96161 optimization opportunities in 25974168 instructions
```

Every word of the executable sections is scanned, except V8 constant
pools under `-m v8`, and the percentages are of those words. Each
ranking lists its top 20 values. Here `x #0xf1357aea2e62a9c5` is the
multiplier of rustc-hash's `FxHasher`, built with four instructions at
every inlined hash, and `w #0x1deb8` is a field offset into rustc's
global context. `-v` adds where to look. It gives the addresses of a
value's first three chains; for a rebuilt value, it gives the function
that builds it most often and its first builds there:

```console
    instructions rebuilds functions  value
            6616     1654       826  x #0xf1357aea2e62a9c5  built 120 times in <__RNvNtCshPlmC27tfnj_16rustc_query_impl9execution25collect_active_query_jobs>: 0x2603918, 0x2603f44, 0x260452c (+117 more)
```

| corpus | chain instructions | distinct values | rebuilt |
| --- | ---: | ---: | ---: |
| librustc_driver | 0.80% | 17,385 | 28.5% |
| clang-24 | 1.10% | 22,502 | 33.6% |
| Firefox libxul.so | 0.61% | 11,753 | not counted |
| HotSpot, javac (every tier) | 17.8% | 44,350 | 63.9% |
| SpiderMonkey, Octane | 10.2% | 7,465 | 58.2% |
| V8, Octane (`-m v8`) | 3.9% | 485 | 73.6% |

The chain instructions are a share of the words scanned, and the
rebuilt ones a share of the chain instructions.

* clang's costliest value is `x #0xbf58476d1ce4e5b9`, splitmix64's
  multiplier. LLVM's `DenseMap` hashes every pointer key by
  multiplying it by that constant (`densemap::detail::mix`). The value
  takes 45,804 instructions in 11,451 chains, 19% of clang's chain
  instructions.
* libxul.so is stripped. Its `.dynsym` bounds 5 functions in the text,
  so its rebuilds go uncounted. Its totals are led by SpiderMonkey's
  `UndefinedValue()` (`x #0xfff9800000000000`, 7,661 chains) and by
  nsresult codes: `NS_ERROR_ILLEGAL_VALUE` (`w #0x80070057`, 3,616)
  and `NS_ERROR_FAILURE` (`w #0x80004005`, 3,337).
* HotSpot's costliest value is `x #0x0`: 112,251 three-instruction
  chains, 26% of its chain instructions, all but 8 of them in the stubs
  C1 and C2 append to each method. The stub
  `isb ; mov x12, #0 ; movk ; movk ; mov x8, #0 ; movk ; movk ; br x8`
  calls the interpreter, and its method and entry address are
  placeholders, patched when the call is resolved. A method's stubs are
  one function, so the same placeholders also lead the rebuilds.
* SpiderMonkey's costliest value is the `JS::Value` Int32 tag,
  `x #0xfff8800000000000` (12,865 chains). `UndefinedValue()` (8,901),
  `Int32Value(2)` and `Int32Value(1)` join it in the top six, between
  runtime pointers. One Baseline blob rebuilds the Int32 tag 2,773
  times.
* V8's costliest value, `x #0x17cb0007c000`, is the address of a typed
  array's backing store. Maglev and TurboFan embed it in the code of
  Octane's Mandreel benchmark, the Bullet physics engine compiled to
  JavaScript: 3,992 chains in 146 functions, most of them followed
  directly by an indexed access such as `str w1, [x3, x0, lsl #2]`.
  One Maglev function rebuilds it 222 times.

Limitations:

* Only move-wide chains count. A constant built by an `orr` + `movk`
  hybrid or encoded in one instruction is not counted, and neither is
  one loaded from a literal pool: [`-l`](#literal-pools--l---literals)
  reports those.
* A W chain zero-extends into its X register, so `w #0x1deb8` and
  `x #0x1deb8` leave the same register contents. They still count as
  two values, and a build of one does not make the other a rebuild.
* A rebuild is a build of the same value earlier in the function, in
  address order. Neither dominance nor liveness is checked.
* A JIT patches many of its constants at runtime. The census cannot
  tell a patch site's placeholder from a constant.
* The functions are `-d`'s. A stripped ELF with only `.dynsym` has
  functions for its exports alone. A binary with no boundaries at all
  is one function per section, which makes every repeated value in a
  section a rebuild.
* With `-s all`, every slice feeds one table.

## Literal pools (`-l`, `--literals`)

`armlint -l` adds a report on the data the code loads PC-relative:
every `ldr` and `ldrsw` (literal), the entries they read, and the pools
those entries form. It is the complement of [`-c`](#constant-chains--c---constants):
the constants the code keeps beside itself instead of building them.

An **entry** is the bytes that one or more loads read at one address
at one size: 4, 8 or 16. A **pool** is a run of adjacent entry words.
Entries are tallied by size and bits, so a value pooled at two
addresses is two entries of one value, and the second is a repeat.

```console
$ ./armlint -l jit.elf
Optimization opportunities by type:
   ...

Literal pools (-l): 16767493 words, 207095 literal loads (1.24%)
  by form: ldr w 0, ldr x 197240, ldrsw 0, ldr s 2008, ldr d 536, ldr q 7311; prfm 0
  not followed: 72 read outside their section, 0 await a relocation
  pool data: 151325 entries in 41753 pools, 1227116 bytes (1.83% of the bytes scanned), the largest pool 3440 bytes
  loads per entry: one 128750, two 11595, 3 or more 10980
  placement: 207023 loads read forward, 0 backward; within 256 bytes 43571, 4KB 98502, 64KB 64950, 1MB 0
  in the code's path: 14295 pools follow a branch over them, and control falls into 808 of those branches
  alignment: 0 of 148083 8-byte and 1367 of 2457 16-byte entries not at a multiple of their size, 339 across a 64-byte line
  values: 42148 distinct; 109177 entries (887844 bytes) repeat a value pooled elsewhere, 7512 (60096 bytes) one in their own pool
  one instruction would build the value of 6186 loads (mov 6186, fmov 0, movi 0), freeing 6186 entries (49488 bytes)
  a move-wide chain for the other w and x loads: 2 instructions 25299, 3 instructions 163909, 4 instructions 1846
  most loaded values:
       loads  entries  value
       25272    25272  x #0xd4200000d4200000
        4082     4082  x #0x373bf354a490
   ...
    (42128 more distinct values)
```

The lines, in order:

* **by form**: the loads by the register they fill. `prfm` (literal)
  is counted but is not a load.
* **not followed**: loads whose entry the report cannot read. One
  reads outside its own section. The other is an object's load whose
  field the linker has yet to fill. Neither line prints when both
  counts are zero.
* **pool data**: the entries, the pools, and the bytes they take, as a
  share of the bytes scanned. In an object, an entry that a relocation
  fills holds an address the file does not have. It counts as an entry
  and is left out of the values.
* **loads per entry**: how many entries one load reads, how many two,
  and how many three or more.
* **placement**: which way each load reads, and how far. A literal
  load reaches 1MB either way.
* **in the code's path**: the pools with an unconditional branch over
  them in the four words before. A pool at a function's end needs no
  such branch. Where the word before the branch lets control through,
  the branch runs every time that code does.
* **alignment**: the 8- and 16-byte entries whose address is not a
  multiple of their size, and those that lie across a 64-byte cache
  line.
* **values**: the distinct values, and the entries past the first of
  each. A repeat elsewhere is a bound: the first copy may be out of
  reach of the loads that read the second. A repeat in its own pool
  is in reach of every load of that pool.
* **one instruction would build**: the loads whose value a `mov`,
  `fmov` or `movi` immediate encodes. These are the loads the
  [literal-load fold](analyses.md#ldr-literal-foldable-to-movfmov-immediate)
  reports. An entry is freed when every load of it folds.
* **a move-wide chain**: for the other `w` and `x` loads, the length
  of the `movz`/`movn` + `movk` chain that builds the value. Two
  instructions take 8 bytes; the load takes 4 and its share of the
  entry, and a cache access.
* **most loaded values**: the top 20, by loads. A value prints as the
  register class of its first load, and an `s` or `d` value that is a
  normal number prints that number too. `-v` adds the addresses of a
  value's first three entries.

The loads are believed where control can be. With a `.symtab` those
are the words the [census](#isa-census--i---isa) counts: the function
symbols' ranges and the code a branch reaches outside them. The
entries are read wherever they are, since a pool as often sits after a
function's symbol as inside it. A word that another load reads is
data and is never a load itself, and under `-m v8` a constant pool's
marker and words are not loads. `-f` believes the loads of that
function alone. Code with no literal load gets the first line only.

Under `-m spidermonkey` the entries of the extended jump table that
ends each code object are not loads either. An entry is a veneer for a
jump or call that leaves the object, `ldr x16` of the next 8 bytes and
`br x16`, and those bytes are two `brk #0` words until the linker needs
the entry. Counted as loads they are a tenth of a dump's, each with an
entry of its own, and `x #0xd4200000d4200000` heads the values. The
report gives them a line instead:

```
  left out: 25217 extended jump table entries, 403472 bytes (ldr x16 + br x16 + the target)
```

Compiled code on Linux has no literal pools. GCC and clang put their
constants in `.rodata` and address them with `adrp`, so every load
below comes from hand-written assembly, a Go assembler, or a JIT.

| input | words | literal loads | pool bytes |
| --- | ---: | ---: | ---: |
| Firefox libxul.so | 29,248,815 | 0 | 0 |
| libLLVM.so.19.1 | 13,666,274 | 0 | 0 |
| libclang-cpp.so.19.1 | 10,930,080 | 0 | 0 |
| Chromium | 61,914,600 | 8 | 16 |
| libavcodec.so.61 | 2,537,556 | 10 | 24 |
| libcrypto.so.3 | 714,314 | 11 | 40 |
| rpi-connect (Go) | 893,001 | 54 | 144 |
| Linux `aes-neon-bs.ko` | 2,037 | 7 | 112 |
| V8, perf jitdump (`-m v8`) | 26,941,130 | 923,752 (3.43%) | 4,036,180 (3.75%) |
| SpiderMonkey, perf jitdump | 16,767,493 | 207,095 (1.24%) | 1,227,116 (1.83%) |

The binaries are Debian 13's on a Raspberry Pi 5. Each jitdump row is
the first 60,000 code objects of one run, converted by
`tools/perfjit2elf.py`.

* libcrypto's nine `ldr q` loads read two entries, among them the
  XTS tweak constant `q #0x00000000000000870000000000000001`. Its
  other two loads are data: the library is stripped, and the values
  they read are a `bl` and a `str`.
* `aes-neon-bs.ko` loads seven byte-shuffle masks for `tbl`, each
  once, all backward: the pool precedes the code.
* 80.7% of V8's entries repeat a value pooled elsewhere. 97,815 of
  them, 19.4% of its pool bytes, repeat one that is already in their
  own pool: `x #0x7eb300000da1` has 9,473 entries and 9,473 loads. V8
  aligns every 8-byte entry, and puts all but 148 of its 48,608 pools
  where no branch is needed. No value needs four move-wide
  instructions, because its addresses fit in 48 bits.
* SpiderMonkey's most loaded value is not a constant.
  `x #0xd4200000d4200000` is two `brk #0` words: the target slot of an
  `ldr x16, .+8 ; br x16` far jump, not yet filled in when the dump
  was written. Those slots are 25,272 of its 151,325 entries.
* SpiderMonkey puts pools in the code's path: 14,295 follow a branch
  over them. Control falls into 808 of those branches; the rest
  follow an instruction that control does not run past.
* SpiderMonkey aligns its 16-byte entries to 8 bytes: 1,367 of 2,457
  are not at a multiple of 16, and 339 lie across a cache line.
* In both engines most loads read a 3-instruction value, a pointer.
  A 2-instruction value is 357,760 of V8's loads and 25,299 of
  SpiderMonkey's.

Limitations:

* A stripped binary has no function ranges, so the data in its text
  decodes as a literal load one word in 32. Such a load shows as a
  value that is an instruction, or as a load not followed.
* A JIT's symbol covers the whole code object, tables included, and
  a table word decodes as a load too. The V8 row's 270 `ldrsw` and
  123 `prfm` are most likely that, against 922,815 `w` and `x` loads.
* A 4-byte and an 8-byte load of one address are two entries.
* Only an object's relocations are read. In a linked image, an entry
  that a dynamic relocation fills counts with the bytes the file
  holds.
* The branch over a pool is looked for in the four words before it,
  landing at most four words past it.
* `tools/perfjit2elf.py` lays the code objects out back to back. It
  keeps each address modulo 64, so the alignment line is right for
  its output; a converter that does not would make it meaningless.
* With `-s all`, every slice feeds one table.
