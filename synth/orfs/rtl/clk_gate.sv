// The SG13G2 body of heliodor_clk_gate: the library's latch-based clock
// gate, the cell the platform maps OPENROAD_CLKGATE to. The platform lists it
// in DONT_USE_CELLS, which keeps the tools from inserting or resizing it but
// not from keeping an instance.
module heliodor_clk_gate (
    input  var logic clk  ,
    input  var logic i_en ,
    output var logic o_clk
);
    sg13g2_lgcp_1 u_icg (.CLK(clk), .GATE(i_en), .GCLK(o_clk));
endmodule
