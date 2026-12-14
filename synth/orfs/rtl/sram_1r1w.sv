// The macro-based bodies of heliodor_sram_1r1w and heliodor_sram_1r1w_wm:
// same names, parameters, ports and read-old behaviour as the generated
// modules. i_erase only models a power-down in simulation and is unused.
module heliodor_sram_1r1w #(
    parameter int unsigned DEPTH = 1024,
    parameter int unsigned WIDTH = 32
) (
    input  var logic                     clk    ,
    input  var logic                     i_re   ,
    input  var logic [$clog2(DEPTH)-1:0] i_raddr,
    output var logic [WIDTH-1:0]         o_rdata,
    input  var logic                     i_we   ,
    input  var logic [$clog2(DEPTH)-1:0] i_waddr,
    input  var logic [WIDTH-1:0]         i_wdata,
    input  var logic                     i_erase
);
    heliodor_orfs_sram #(.DEPTH(DEPTH), .WIDTH(WIDTH)) u_core (
        .clk, .i_re, .i_raddr, .o_rdata, .i_we, .i_waddr, .i_wdata, .i_wmask('1));
endmodule

module heliodor_sram_1r1w_wm #(
    parameter  int unsigned DEPTH = 1024,
    parameter  int unsigned WIDTH = 64,
    parameter  int unsigned UNIT  = 8,
    localparam int unsigned WM_W  = WIDTH / UNIT
) (
    input  var logic                     clk    ,
    input  var logic                     i_re   ,
    input  var logic [$clog2(DEPTH)-1:0] i_raddr,
    output var logic [WIDTH-1:0]         o_rdata,
    input  var logic                     i_we   ,
    input  var logic [$clog2(DEPTH)-1:0] i_waddr,
    input  var logic [WIDTH-1:0]         i_wdata,
    input  var logic [WM_W-1:0]          i_wmask,
    input  var logic                     i_erase
);
    logic [WIDTH-1:0] bm;

    for (genvar k = 0; k < WM_W; k++) begin : g_bm
        assign bm[k*UNIT+:UNIT] = {UNIT{i_wmask[k]}};
    end

    heliodor_orfs_sram #(.DEPTH(DEPTH), .WIDTH(WIDTH)) u_core (
        .clk, .i_re, .i_raddr, .o_rdata, .i_we, .i_waddr, .i_wdata, .i_wmask(bm));
endmodule

// A read-old 1R1W RAM with a bit mask on heliodor_orfs_ram2p.
//
// Writes reach the array one cycle late from a one-entry buffer, so a read
// misses only the buffered write. A read of the buffered row idles port A
// and has port B write the row and read it back, which yields the row with
// every earlier write and keeps the macro from reading and writing one row
// on both ports in the same cycle.
//
// A narrow array packs F rows into one macro row, as many as fit in 32 bits
// while the macro keeps at least 256 rows, to save macros. The buffered
// write then masks its lane, and a read selects its lane.
//
// The buffer has no reset, like the rows: a spurious first write lands on a
// row that is undefined until written anyway.
module heliodor_orfs_sram #(
    parameter  int unsigned DEPTH = 1024,
    parameter  int unsigned WIDTH = 32,
    localparam int unsigned AW    = $clog2(DEPTH)
) (
    input  var logic             clk    ,
    input  var logic             i_re   ,
    input  var logic [AW-1:0]    i_raddr,
    output var logic [WIDTH-1:0] o_rdata,
    input  var logic             i_we   ,
    input  var logic [AW-1:0]    i_waddr,
    input  var logic [WIDTH-1:0] i_wdata,
    input  var logic [WIDTH-1:0] i_wmask
);
    function automatic int unsigned fold(int unsigned d, int unsigned w);
        int unsigned f = 1;
        while (2 * f * w <= 32 && d % (2 * f) == 0 && d / (2 * f) >= 256) f = 2 * f;
        return f;
    endfunction

    localparam int unsigned F   = fold(DEPTH, WIDTH);
    localparam int unsigned SH  = $clog2(F);
    localparam int unsigned LW  = F > 1 ? SH : 1;
    localparam int unsigned PD  = DEPTH / F;
    localparam int unsigned PAW = $clog2(PD);
    localparam int unsigned PW  = WIDTH * F;

    logic             wb_v, col, sel_q;
    logic [AW-1:0]    wb_a;
    logic [WIDTH-1:0] wb_d, wb_m;
    logic [PAW-1:0]   pra, pwa;
    logic [LW-1:0]    rl, wl, rl_q;
    logic [PW-1:0]    a_q, b_q, row;

    assign pra = PAW'(i_raddr >> SH);
    assign pwa = PAW'(wb_a >> SH);
    assign rl  = F > 1 ? LW'(i_raddr) : '0;
    assign wl  = F > 1 ? LW'(wb_a) : '0;
    assign col = i_re && wb_v && pra == pwa;

    always_ff @(posedge clk) begin
        wb_v <= i_we;
        if (i_we) begin
            wb_a <= i_waddr;
            wb_d <= i_wdata;
            wb_m <= i_wmask;
        end
        if (i_re) begin
            sel_q <= col;
            rl_q  <= rl;
        end
    end
    assign row     = sel_q ? b_q : a_q;
    assign o_rdata = row[rl_q*WIDTH+:WIDTH];

    heliodor_orfs_ram2p #(.DEPTH(PD), .WIDTH(PW)) u_ram (
        .clk   (clk                   ),
        .a_en  (i_re && !col          ),
        .a_addr(pra                   ),
        .a_dout(a_q                   ),
        .b_en  (wb_v                  ),
        .b_rd  (col                   ),
        .b_addr(pwa                   ),
        .b_din ({F{wb_d}}             ),
        .b_bm  (PW'(wb_m) << (wl*WIDTH)),
        .b_dout(b_q                   )
    );
endmodule
