![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Scheme-78: the 1978 MIT SIMPLE Lisp processor

Scheme-78 reimplements SIMPLE, the microcoded Lisp processor of MIT AI
Memo 514 (Steele and Sussman, 1979) one one TinyTapeout tile. It evaluates
S-expressions held as 11-bit typed words,
`{type[2:0], addr[7:0]}`. Two cooperating microcoded controllers do the
work: EVAL interprets the program, and GC allocates and accesses list
memory on EVAL's behalf. The 256-word list memory is external; the
RP2350 on the Tiny Tapeout demo board emulates it over the memo's
multiplexed memory bus.

- [Project documentation](docs/info.md): how it works, the pinout and
  how to test it.
- `src/scheme78_core.v`: the datapath, buses, dispatch and strobes, laid
  out in the memo's order.
- `src/s78_eval_decode.v`, `src/s78_gc_decode.v`: the two control
  decoders, generated from a transcription of the memo's assembled
  microcode listing, with one erratum (E1) applied; the header names it
  and the affected rows are marked.
- `src/tt_um_scheme78.v`: the Tiny Tapeout pin adapter.
- `test/`: the cocotb test, which runs the quote-T program and checks
  the bus trace cycle by cycle.

## Attribution

The control decoders are derived from the SIMPLE microcode listing of
G. L. Steele Jr. and G. J. Sussman, "Design of LISP-Based Processors, or
SCHEME: A Dielectric LISP, or Finite Memories Considered Harmful, or
LAMBDA: The Ultimate Opcode", MIT AI Memo 514, March 1979.
(C) Massachusetts Institute of Technology 1979. The listing was typed
from the facsimile in MIT DSpace, handle
[1721.1/5731](https://dspace.mit.edu/handle/1721.1/5731), `AIM-514.pdf`,
PDF pages 49-52, and cross-checked word for word against Steele's
archived assembler output of the same microcode (listing /22), from the
Scheme chip files of the MIT AI Lab PDP-10, courtesy of Guy Steele.

Everything else in this repository is under the BSD 2-clause license.
