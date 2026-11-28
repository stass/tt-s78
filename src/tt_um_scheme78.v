// tt_um_stass_scheme78 -- Tiny Tapeout pin adapter for the Scheme-78 core.
//
// Maps the core's memory bus onto the Tiny Tapeout pins:
//   ui_in[7:0], uio_in[2:0]   the 11-bit return word from the memory
//   uo_out[7:0], uio[5:3]     the bus pins: S under a strobe, otherwise
//                             the micro-PC trace {es, gs[4:0]}
//   uio[6], uio[7]            the posted ADR and WRITE strobes
// The memory (the RP2350 on the demo board) samples the pins after each
// rising edge and presents the return word before the next one
// (design.md 7.7).

`default_nettype none

module tt_um_stass_scheme78 (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    wire [10:0] mem_rdata;
    wire [10:0] mem_bus_out;
    wire        mem_adr;
    wire        mem_write;
    wire [5:0]  upc_eval;
    wire [5:0]  upc_gc;

    // The return word uses input-only pins plus three bidirectionals held as inputs.
    assign mem_rdata = {uio_in[2:0], ui_in[7:0]};

    // The micro-PC trace. The memory reads S only in a
    // sample with a strobe: under ADR it latches S[7:0] as the address,
    // under WRITE it stores all eleven bits, and in any other sample it
    // ignores the bus pins, as the memo's memory does "when both lines
    // are low". Those samples carry the micro-PCs instead, so a host can
    // follow both controllers cycle by cycle. gs[5] does not fit in
    // eleven bits; the host derives it from the listing, because dispatch
    // writes only bits 3:0 of the next state.
    //
    // Every input of the multiplexer is a flop loaded at the same edge
    // (S, ADR, WRITE, es, gs), so the pins settle after each rising edge
    // and hold until the next one.
    wire        strobe   = mem_adr | mem_write;
    wire [10:0] bus_pins = strobe ? mem_bus_out : {upc_eval, upc_gc[4:0]};

    assign uo_out  = bus_pins[7:0];
    assign uio_out = {mem_write, mem_adr, bus_pins[10:8], 3'b000};
    assign uio_oe  = 8'b1111_1000; // 1 = output, 0 = input

    // uio[7:3] are outputs, so their input path is unused; gs[5] is not
    // shown (above).
    wire _unused = &{1'b0, uio_in[7:3], upc_gc[5]};

    scheme78_core core (
        .clk         (clk),
        .rst_n       (rst_n),
        .ena         (ena),
        .mem_rdata   (mem_rdata),
        .mem_bus_out (mem_bus_out),
        .mem_adr     (mem_adr),
        .mem_write   (mem_write),
        .upc_eval    (upc_eval),
        .upc_gc      (upc_gc)
    );
endmodule

`default_nettype wire
