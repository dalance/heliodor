// A DEPTH x WIDTH array of IHP SG13G2 2P macros: port A reads, port B writes
// with a bit mask and can read its own row back (write-through). Rows are
// tiled 32 bits wide and, past 1024 rows, banked by the upper address bits.
//
// Both douts are registered and hold their value while their port is idle.
// The macro has no conflict handling: callers must not read a row on port A
// while port B writes it.
module heliodor_orfs_ram2p #(
    parameter int unsigned DEPTH = 256,
    parameter int unsigned WIDTH = 32,
    localparam int unsigned AW   = $clog2(DEPTH)
) (
    input  var logic             clk   ,
    input  var logic             a_en  ,
    input  var logic [AW-1:0]    a_addr,
    output var logic [WIDTH-1:0] a_dout,
    input  var logic             b_en  ,
    input  var logic             b_rd  ,
    input  var logic [AW-1:0]    b_addr,
    input  var logic [WIDTH-1:0] b_din ,
    input  var logic [WIDTH-1:0] b_bm  ,
    output var logic [WIDTH-1:0] b_dout
);
    localparam int unsigned MD  = DEPTH <= 256 ? 256 : DEPTH <= 512 ? 512 : 1024;
    localparam int unsigned MAW = $clog2(MD);
    localparam int unsigned NB  = (DEPTH + MD - 1) / MD;
    localparam int unsigned BW  = NB > 1 ? $clog2(NB) : 1;
    localparam int unsigned TW  = 32;
    localparam int unsigned NT  = (WIDTH + TW - 1) / TW;
    localparam int unsigned PW  = NT * TW;

    logic [MAW-1:0] ra, wa;
    logic [BW-1:0]  rb, wb, rb_q, wb_q;
    logic [PW-1:0]  din, bm;
    logic [PW-1:0]  a_q [NB];
    logic [PW-1:0]  b_q [NB];

    assign ra  = MAW'(a_addr);
    assign wa  = MAW'(b_addr);
    assign rb  = NB > 1 ? BW'(a_addr >> MAW) : '0;
    assign wb  = NB > 1 ? BW'(b_addr >> MAW) : '0;
    assign din = PW'(b_din);
    assign bm  = PW'(b_bm);

    always_ff @(posedge clk) begin
        if (a_en) rb_q <= rb;
        if (b_en && b_rd) wb_q <= wb;
    end
    assign a_dout = WIDTH'(a_q[NB > 1 ? rb_q : 0]);
    assign b_dout = WIDTH'(b_q[NB > 1 ? wb_q : 0]);

    for (genvar k = 0; k < NB; k++) begin : g_bank
        for (genvar t = 0; t < NT; t++) begin : g_tile
            heliodor_orfs_ram2p_macro #(.MD(MD)) u_ram (
                .clk   (clk                        ),
                .a_men (a_en && rb == k            ),
                .a_addr(ra                         ),
                .a_dout(a_q[k][t*TW+:TW]           ),
                .b_men (b_en && wb == k            ),
                .b_ren (b_rd                       ),
                .b_addr(wa                         ),
                .b_din (din[t*TW+:TW]              ),
                .b_bm  (bm[t*TW+:TW]               ),
                .b_dout(b_q[k][t*TW+:TW]           )
            );
        end
    end
endmodule

// One MD x 32 macro with the BIST inputs tied off.
module heliodor_orfs_ram2p_macro #(
    parameter int unsigned MD   = 256,
    localparam int unsigned MAW = $clog2(MD)
) (
    input  var logic           clk   ,
    input  var logic           a_men ,
    input  var logic [MAW-1:0] a_addr,
    output var logic [31:0]    a_dout,
    input  var logic           b_men ,
    input  var logic           b_ren ,
    input  var logic [MAW-1:0] b_addr,
    input  var logic [31:0]    b_din ,
    input  var logic [31:0]    b_bm  ,
    output var logic [31:0]    b_dout
);
`define HELIODOR_RAM2P_PORTS \
        .A_CLK(clk), .A_MEN(a_men), .A_WEN(1'b0), .A_REN(1'b1), .A_ADDR(a_addr), \
        .A_DIN('0), .A_DLY(1'b1), .A_DOUT(a_dout), .A_BM('0), \
        .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0), .A_BIST_WEN(1'b0), \
        .A_BIST_REN(1'b0), .A_BIST_ADDR('0), .A_BIST_DIN('0), .A_BIST_BM('0), \
        .B_CLK(clk), .B_MEN(b_men), .B_WEN(1'b1), .B_REN(b_ren), .B_ADDR(b_addr), \
        .B_DIN(b_din), .B_DLY(1'b1), .B_DOUT(b_dout), .B_BM(b_bm), \
        .B_BIST_CLK(1'b0), .B_BIST_EN(1'b0), .B_BIST_MEN(1'b0), .B_BIST_WEN(1'b0), \
        .B_BIST_REN(1'b0), .B_BIST_ADDR('0), .B_BIST_DIN('0), .B_BIST_BM('0)
    if (MD == 256) begin : g_256
        RM_IHPSG13_2P_256x32_c2_bm_bist u_ram (`HELIODOR_RAM2P_PORTS);
    end else if (MD == 512) begin : g_512
        RM_IHPSG13_2P_512x32_c2_bm_bist u_ram (`HELIODOR_RAM2P_PORTS);
    end else begin : g_1024
        RM_IHPSG13_2P_1024x32_c2_bm_bist u_ram (`HELIODOR_RAM2P_PORTS);
    end
`undef HELIODOR_RAM2P_PORTS
endmodule
