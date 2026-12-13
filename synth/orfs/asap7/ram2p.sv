// One MD x 32 FakeRAM2.0 macro (synth/orfs/asap7/fakeram.py). Port B always
// writes under its bit mask, like the IHP macro.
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
        .clk_a(clk), .ce_a(a_men), .we_a(1'b0), .addr_a(a_addr), .din_a('0), \
        .dout_a(a_dout), \
        .clk_b(clk), .ce_b(b_men), .we_b(1'b1), .addr_b(b_addr), .din_b(b_din), \
        .mask_b(b_bm), .dout_b(b_dout)
    if (MD == 256) begin : g_256
        heliodor_fakeram7_2p_256x32 u_ram (`HELIODOR_RAM2P_PORTS);
    end else if (MD == 512) begin : g_512
        heliodor_fakeram7_2p_512x32 u_ram (`HELIODOR_RAM2P_PORTS);
    end else begin : g_1024
        heliodor_fakeram7_2p_1024x32 u_ram (`HELIODOR_RAM2P_PORTS);
    end
`undef HELIODOR_RAM2P_PORTS
endmodule
