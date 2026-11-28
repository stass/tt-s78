# SPDX-License-Identifier: Apache-2.0

"""Smoke test: run the quote-T image and compare the memory trace.

The test plays the memory, as the RP2350 does on the demo board
(docs/design.md 7.7): after each rising edge it samples S and the strobes,
latches the address on ADR, stores S on WRITE, and presents the word at
the latched address before the next edge. It runs on the RTL and, in
Tiny Tapeout's gate-level job, on the placed-and-routed netlist.
"""

from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

IMAGE = Path(__file__).parent / "scheme78_quote_T.hex"
MAX_CYCLES = 100

# design.md Appendix B: the run with erratum E1. Each entry is
# (cycle, kind, address, word); cycle n commits at the (n+1)-th rising edge
# after reset release, and its strobe is visible after that edge.
EXPECTED = [
    (0, "A", 0x04, None),
    (7, "A", 0x05, None),
    (12, "A", 0x07, None),
    (19, "A", 0x05, None),
    (23, "A", 0x06, None),
    (26, "A", 0x06, None),
    (28, "W", 0x06, 0x102),
]

# design.md Appendix B: (EVAL, GC) micro-PCs of cycles 0 to 28, octal.
# After edge n the pins show cycle n's strobe, or without one the micro-PCs
# of cycle n + 1, the microinstruction running until the next edge.
MICRO_PCS = [
    (0o00, 0o00), (0o00, 0o01), (0o01, 0o02), (0o01, 0o20), (0o33, 0o02),
    (0o33, 0o24), (0o33, 0o07), (0o33, 0o10), (0o33, 0o11), (0o33, 0o12),
    (0o33, 0o13), (0o17, 0o02), (0o17, 0o21), (0o17, 0o06), (0o30, 0o02),
    (0o30, 0o35), (0o45, 0o02), (0o45, 0o22), (0o45, 0o03), (0o45, 0o04),
    (0o45, 0o05), (0o45, 0o06), (0o06, 0o02), (0o06, 0o21), (0o06, 0o06),
    (0o71, 0o02), (0o71, 0o33), (0o71, 0o15), (0o71, 0o16),
]


def trace_word(es, gs):
    """The bus pins without a strobe: {es, gs[4:0]} (design.md 7.7)."""
    return es << 5 | gs & 0o37


def load_image(path):
    words = [int(line, 16) for line in path.read_text().split() if not line.startswith("//")]
    assert len(words) == 256 and all(w <= 0x7FF for w in words), f"{path}: not an s78 image"
    return words


def present(dut, word):
    """Drive the 11-bit return word: address on ui_in, type on uio_in[2:0]."""
    dut.ui_in.value = word & 0xFF
    dut.uio_in.value = word >> 8


@cocotb.test()
async def test_quote_t(dut):
    ram = load_image(IMAGE)
    latched = 0

    # The template's 10 us clock. The firmware owns the real clock.
    cocotb.start_soon(Clock(dut.clk, 10, unit="us").start())

    # Reset (design.md 7.6): two rising edges with rst_n low, ram[0] on
    # the return pins; release while the clock is low.
    dut.ena.value = 1
    dut.rst_n.value = 0
    present(dut, ram[latched])
    await FallingEdge(dut.clk)
    for _ in range(2):
        await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1

    trace, traced = [], []
    for cycle in range(MAX_CYCLES):
        await RisingEdge(dut.clk)
        # 1 us after the edge: ample for the gate-level run's unit delays.
        await Timer(1, unit="us")
        # int() raises on an X or Z bit: under Icarus's four-state
        # simulation this is the check that no unknown reaches the pins.
        out = int(dut.uio_out.value)
        bus = (out >> 3 & 0x7) << 8 | int(dut.uo_out.value)
        adr, write = out >> 6 & 1, out >> 7 & 1
        assert not (adr and write), f"cycle {cycle}: ADR and WRITE together"
        if adr:
            latched = bus & 0xFF
            trace.append((cycle, "A", latched, None))
        if write:
            ram[latched] = bus
            trace.append((cycle, "W", latched, bus))
        if not (adr or write):
            traced.append((cycle, bus))
        present(dut, ram[latched])
        if write and latched == 6:
            break

    for entry in trace:
        dut._log.info("C %d %s %02x %s", entry[0], entry[1], entry[2], "" if entry[3] is None else f"{entry[3]:03x}")
    assert ram[6] == 0x102, f"location 6 holds {ram[6]:03x}, expected 102"
    assert trace == EXPECTED, f"trace differs from design.md Appendix B: {trace}"
    expected_upcs = [(cycle, trace_word(*MICRO_PCS[cycle + 1])) for cycle, _ in traced]
    assert traced == expected_upcs, f"micro-PC trace differs from design.md Appendix B: {traced}"
