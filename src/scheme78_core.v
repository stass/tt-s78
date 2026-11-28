// scheme78_core -- SIMPLE, the Scheme-78 processor of MIT AI Memo 514.
//
// Two microcoded controllers share one datapath:
//   EVAL (micro-PC es) walks the program graph with registers V X N L C;
//   GC   (micro-PC gs) does every memory access, with registers P Q R S.
// EVAL asks GC for list operations through its GCOP field; GC answers by
// asserting STEP-EVAL, the only thing that lets EVAL's micro-PC advance.
// The control words come from the generated decoders (s78_*_decode.v,
// made by tools/s78gen from the memo's listing). This file holds only the
// datapath, the buses, the dispatch and the memory strobes.
//
// Memory is external: S, ADR and WRITE are flops posted after each rising
// edge, and the memory presents the word at the last ADR address on
// mem_rdata before the next edge. The micro-PCs leave the
// core too, for the pin adapter's micro-PC trace.

`default_nettype none

module scheme78_core (
    input  wire        clk,         // single rising-edge clock, owned by the RP2350
    input  wire        rst_n,       // synchronous, active low
    input  wire        ena,         // Tiny Tapeout enable; unused
    input  wire [10:0] mem_rdata,   // {type, address} presented by the memory
    output wire [10:0] mem_bus_out, // the S register
    output wire        mem_adr,     // registered ADR
    output wire        mem_write,   // registered WRITE
    output wire [5:0]  upc_eval,    // es, EVAL's micro-PC
    output wire [5:0]  upc_gc       // gs, GC's micro-PC
);

    // A word is {type[2:0], address[7:0]}; [10:8] is the type half and
    // [7:0] the address half. The two halves are separate buses that can
    // be bridged independently, so most signals below come in pairs.

    // ---- State: 110 flip-flops (invariant I15) ---------------------------

    reg  [5:0]  es, gs;              // EVAL and GC micro-PCs
    reg  [10:0] v, x, n, l, c;       // EVAL: value, expression, args, list, stack
    reg  [7:0]  p;                   // GC: free pointer (address only)
    reg  [10:0] q, r, s;             // GC: work registers; S is the memory bus
    reg         adr_q, wr_q;         // memory strobes, posted with S

    // ---- Control words ---------------------------------------------------

    wire       e_et_lit, e_ea_lit, e_eaz_etz_disp, e_et_disp;
    wire       e_rdc, e_rdl, e_rdn, e_rdx_inc, e_rdx, e_rdv;
    wire       e_ldc, e_ldl, e_ldn, e_ldx, e_ldv;
    wire [3:0] e_gcop;
    wire [2:0] e_lit;
    wire [5:0] e_nstate;

    s78_eval_decode eval_decode (
        .state(es),
        .et_lit(e_et_lit), .ea_lit(e_ea_lit),
        .eaz_etz_disp(e_eaz_etz_disp), .et_disp(e_et_disp),
        .rdc(e_rdc), .rdl(e_rdl), .rdn(e_rdn), .rdx_inc(e_rdx_inc), .rdx(e_rdx), .rdv(e_rdv),
        .ldc(e_ldc), .ldl(e_ldl), .ldn(e_ldn), .ldx(e_ldx), .ldv(e_ldv),
        .gcop(e_gcop), .lit(e_lit), .nstate(e_nstate)
    );

    wire       g_ga_zero_disp, g_gcop_disp, g_write, g_adr;
    wire       g_rdr, g_rdq, g_rdp_inc, g_rdp;
    wire       g_lds, g_ldr, g_ldq, g_ldp;
    wire       g_conn_i, g_conn_et, g_conn_ea, g_step_eval;
    wire [5:0] g_nstate;

    s78_gc_decode gc_decode (
        .state(gs),
        .ga_zero_disp(g_ga_zero_disp), .gcop_disp(g_gcop_disp),
        .write(g_write), .adr(g_adr),
        .rdr(g_rdr), .rdq(g_rdq), .rdp_inc(g_rdp_inc), .rdp(g_rdp),
        .lds(g_lds), .ldr(g_ldr), .ldq(g_ldq), .ldp(g_ldp),
        .conn_i(g_conn_i), .conn_et(g_conn_et), .conn_ea(g_conn_ea),
        .step_eval(g_step_eval), .nstate(g_nstate)
    );

    // ---- Bus sources ---------------------------------------------
    //
    // The original buses were wired: every enabled register drove the
    // lines. Here each half is the OR of its enabled sources (an AND-OR
    // mux). This equals "the one driver's value" because s78gen proves
    // that no reachable (EVAL, GC) state pair enables two drivers on one
    // half (I4); the S78_CHECKS block below asserts it in simulation.
    // An undriven half reads 0.

    // RDX+ reads X with its address plus one, wrapping 255 to 0; the type
    // is never incremented. Likewise P+1 for GC.
    wire [7:0] x_inc = x[7:0] + 8'd1;
    wire [7:0] p_inc = p + 8'd1;

    // An EVAL literal is a 3-bit field. On the type half it is the type
    // itself; on the address half it is shifted left by one, because the
    // memo's literal addresses are the even locations 0, 2, ..., 14 (NIL
    // at 0, T at 2, and so on).
    wire [7:0] ea_src = ({8{e_rdv}}     & v[7:0]) | ({8{e_rdx}} & x[7:0])
                      | ({8{e_rdx_inc}} & x_inc)  | ({8{e_rdn}} & n[7:0])
                      | ({8{e_rdl}}     & l[7:0]) | ({8{e_rdc}} & c[7:0])
                      | ({8{e_ea_lit}}  & {4'b0000, e_lit, 1'b0});
    wire [2:0] et_src = ({3{e_rdv}}               & v[10:8])
                      | ({3{e_rdx | e_rdx_inc}}   & x[10:8])
                      | ({3{e_rdn}} & n[10:8])    | ({3{e_rdl}} & l[10:8])
                      | ({3{e_rdc}} & c[10:8])    | ({3{e_et_lit}} & e_lit);

    // P holds an address only. RDP and RDP+ drive the G type half too,
    // with zeros, so they count as its drivers in the I4 analysis.
    // CONN-I connects the memory's return word to the G bus.
    wire [7:0] ga_src = ({8{g_rdp}}    & p)      | ({8{g_rdp_inc}} & p_inc)
                      | ({8{g_rdq}}    & q[7:0]) | ({8{g_rdr}}     & r[7:0])
                      | ({8{g_conn_i}} & mem_rdata[7:0]);
    wire [2:0] gt_src = ({3{g_rdq}}    & q[10:8]) | ({3{g_rdr}} & r[10:8])
                      | ({3{g_conn_i}} & mem_rdata[10:8]);

    // ---- Bridges --------------------------------------------------------
    //
    // CONN-EA joins the two address halves and CONN-ET the two type
    // halves. Each bus ORs in the other side's *sources*, never the other
    // bus, so the bridge has no combinational loop.
    wire [7:0] e_a = ea_src | ({8{g_conn_ea}} & ga_src);
    wire [7:0] g_a = ga_src | ({8{g_conn_ea}} & ea_src);
    wire [2:0] e_t = et_src | ({3{g_conn_et}} & gt_src);
    wire [2:0] g_t = gt_src | ({3{g_conn_et}} & et_src);

    // ---- Next state -----------------------------------------------------
    //
    // Dispatch ORs data into the low bits of the row's next state, so a
    // dispatch table is a block of rows whose base address has zeros where
    // the data lands. A base with ones there masks those data bits (POPJ1
    // masks the top type bit, so types 4-7 alias 0-3).
    //
    // EA-ZERO and ET-ZERO land on bits 2 and 1, not 4 and 3: the memo's
    // "bits 3 and 4 of NSTATE" counts from the most significant bit, and
    // the listing's dispatch tables are aligned that way.
    wire ea_zero = ~|e_a;
    wire et_zero = ~|e_t;
    wire ga_zero = ~|g_a;

    wire [5:0] e_next = e_nstate
                      | ({6{e_et_disp}}      & {3'b000, e_t})
                      | ({6{e_eaz_etz_disp}} & {3'b000, ea_zero, et_zero, 1'b0});
    wire [5:0] g_next = g_nstate
                      | ({6{g_gcop_disp}}    & {2'b00, e_gcop})
                      | ({6{g_ga_zero_disp}} & {5'b00000, ga_zero});

    // ---- Control registers -------------------------------------------------
    //
    // Only the micro-PCs and the strobes are reset:
    // reset puts both controllers in state 00, whose microcode loads every
    // datapath register it needs before using it, exactly as the
    // original's STUFF initialization did. The datapath therefore needs no
    // reset, which saves area.
    //
    // EVAL advances only when GC asserts STEP-EVAL. While it waits, its
    // microinstruction stays active and its loads below repeat every
    // cycle; the microcode never reads and loads the same register, so
    // the repetition is harmless and the last one, in the STEP-EVAL
    // cycle, is the one that counts. Gating the loads
    // would add logic and change nothing at STEP-EVAL boundaries.
    always @(posedge clk) begin
        if (!rst_n) begin
            es    <= 6'o00;
            gs    <= 6'o00;
            adr_q <= 1'b0;
            wr_q  <= 1'b0;
        end else begin
            if (g_step_eval) es <= e_next;
            gs    <= g_next;
            adr_q <= g_adr;
            wr_q  <= g_write;
        end
    end

    // ---- Datapath registers ------------------------------------------------
    //
    // S loads at the same edge as the strobes, so a microinstruction with
    // LDS and ADR posts the new address together with ADR. A combinational
    // ADR beside a registered S would show the memory the old S.
    always @(posedge clk) begin
        if (e_ldv) v <= {e_t, e_a};
        if (e_ldx) x <= {e_t, e_a};
        if (e_ldn) n <= {e_t, e_a};
        if (e_ldl) l <= {e_t, e_a};
        if (e_ldc) c <= {e_t, e_a};
        if (g_ldp) p <= g_a;
        if (g_ldq) q <= {g_t, g_a};
        if (g_ldr) r <= {g_t, g_a};
        if (g_lds) s <= {g_t, g_a};
    end

    assign mem_bus_out = s;
    assign mem_adr     = adr_q;
    assign mem_write   = wr_q;
    assign upc_eval    = es;
    assign upc_gc      = gs;

    // Tiny Tapeout holds ena at 1 while the design is selected, and an
    // unselected design sees no clock, so ena gates nothing.
    wire _unused = &{1'b0, ena};

    // ---- Simulation and formal checks -------------------------------
    //
    // Never defined in the Tiny Tapeout flow, so the synthesized source
    // stays Verilog-2005. Yosys (read -formal) accepts only a bare
    // `assert (c);`, the simulators also take an action block, hence the
    // macro.
`ifdef S78_CHECKS
`ifdef FORMAL
  `define S78_ASSERT(c, m) assert (c);
`else
  `define S78_ASSERT(c, m) assert (c) else $error m;
`endif
    // Enabled sources per bus half; a bridge adds the other side's. These
    // lists repeat the AND-OR terms above by name. A source missing here
    // would still be caught twice over: s78gen counts drivers for every
    // reachable state pair (I4), and the lockstep reference model raises
    // on any second driver.
    wire [3:0] n_ea = $countones({e_rdv, e_rdx, e_rdx_inc, e_rdn, e_rdl, e_rdc, e_ea_lit});
    wire [3:0] n_et = $countones({e_rdv, e_rdx, e_rdx_inc, e_rdn, e_rdl, e_rdc, e_et_lit});
    wire [3:0] n_g  = $countones({g_rdp, g_rdp_inc, g_rdq, g_rdr, g_conn_i});  // both G halves

    always @(posedge clk)
        if (rst_n) begin
            `S78_ASSERT(n_ea + (g_conn_ea ? n_g : 4'd0) <= 1 && n_g + (g_conn_ea ? n_ea : 4'd0) <= 1
                     && n_et + (g_conn_et ? n_g : 4'd0) <= 1 && n_g + (g_conn_et ? n_et : 4'd0) <= 1,
                        ("s78: bus conflict es=%o gs=%o", es, gs))
            // A cheap tripwire: the last used states. s78gen's
            // I6 analysis and the pair lemma below are the real checks.
            `S78_ASSERT(es <= 6'o71 && gs <= 6'o57, ("s78: unused state es=%o gs=%o", es, gs))
            `S78_ASSERT(!(g_adr && g_write), ("s78: ADR with WRITE gs=%o", gs))
        end

`ifdef FORMAL
    // Two more properties for the SBY proof (formal/core.sby). The pair
    // lemma is what makes the bus property inductive: k-induction may
    // start from any state satisfying the asserts, and this rules out
    // the unreachable (es, gs) pairs. s78_pairs.v is generated by s78gen.
    `include "s78_pairs.v"

    // The proof starts in reset; everything else, the datapath included,
    // starts unconstrained. (An initial value is fine here: FORMAL only.)
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;
    always @* if (!f_past_valid) assume (!rst_n);

    always @(posedge clk)
        if (f_past_valid) begin
            assert (s78_pair_ok(es, gs));
            // I1: EVAL advances only in a cycle after STEP-EVAL.
            if ($past(rst_n) && es != $past(es)) assert ($past(g_step_eval));
        end

    // Witnesses for `sby core.sby cover`: a proof over unreachable states
    // would be vacuous, so show that a run ends both ways, with a result
    // (EVAL in DEAD) and with exhausted memory (GC in GCDEAD).
    always @(posedge clk)
        if (f_past_valid && rst_n) begin
            cover (es == 6'o07);
            cover (gs == 6'o41);
        end
`endif
`undef S78_ASSERT
`endif

endmodule

`default_nettype wire
