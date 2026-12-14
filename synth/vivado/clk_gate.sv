// The Vivado body of heliodor_clk_gate: the clock passes through. The design
// is correct with every gated clock running, so this keeps the clock tree
// out of the logic depth that the synthesis looks at.
module heliodor_clk_gate (
    input  var logic clk  ,
    input  var logic i_en ,
    output var logic o_clk
);
    assign o_clk = clk;
endmodule
