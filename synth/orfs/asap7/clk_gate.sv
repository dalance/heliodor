// The ASAP7 body of heliodor_clk_gate: the library's latch-based clock gate,
// the cell the platform maps OPENROAD_CLKGATE to. The platform lists it in
// DONT_USE_CELLS, which keeps the tools from inserting or resizing it but not
// from keeping an instance.
module heliodor_clk_gate (
    input  var logic clk  ,
    input  var logic i_en ,
    output var logic o_clk
);
    ICGx1_ASAP7_75t_R u_icg (.CLK(clk), .ENA(i_en), .SE(1'b0), .GCLK(o_clk));
endmodule
