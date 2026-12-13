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
