// Random lockstep of the macro-based heliodor_sram_1r1w and
// heliodor_sram_1r1w_wm against the generated ones (renamed ref_*), on
// folded, banked, odd and wide shapes. Every row is written before the
// comparison starts. Also stops if port A reads a macro row that port B
// writes. Prints "PASSED" or stops at the first failure.
module tb_sram_1r1w;
    localparam int unsigned CYCLES = 200000;

    logic clk = 1'b0;
    always #5 clk = !clk;

    int cyc = 0;

    tb_sram_1r1w_pair #(.DEPTH(4096), .WIDTH(1))    u_f16 (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(4096), .WIDTH(13))   u_f2  (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(1024), .WIDTH(3))    u_f4  (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(4096), .WIDTH(30))   u_bnk (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(200),  .WIDTH(40))   u_odd (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(64),   .WIDTH(1024), .UNIT(8))  u_dc (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(256),  .WIDTH(256),  .UNIT(64)) u_ic (.clk, .cyc);
    tb_sram_1r1w_pair #(.DEPTH(1024), .WIDTH(8),    .UNIT(4))  u_wf (.clk, .cyc);

    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (cyc == CYCLES) begin
            $display("PASSED %0d cycles, collisions %0d %0d %0d %0d %0d %0d %0d %0d", cyc,
                     u_f16.byp, u_f2.byp, u_f4.byp, u_bnk.byp, u_odd.byp, u_dc.byp,
                     u_ic.byp, u_wf.byp);
            $finish;
        end
    end
endmodule

// UNIT 0 pairs heliodor_sram_1r1w, any other UNIT heliodor_sram_1r1w_wm.
module tb_sram_1r1w_pair #(
    parameter int unsigned DEPTH = 1024,
    parameter int unsigned WIDTH = 32,
    parameter int unsigned UNIT  = 0
) (
    input var logic clk,
    input var int   cyc
);
    localparam int unsigned AW   = $clog2(DEPTH);
    localparam int unsigned WM_W = UNIT == 0 ? 1 : WIDTH / UNIT;

    logic             re, we;
    logic [AW-1:0]    ra, wa;
    logic [WIDTH-1:0] wd, q_ref, q_dut;
    logic [WM_W-1:0]  wm;

    if (UNIT == 0) begin : g_plain
        ref_sram_1r1w #(.DEPTH(DEPTH), .WIDTH(WIDTH)) u_ref (
            .clk, .i_re(re), .i_raddr(ra), .o_rdata(q_ref), .i_we(we), .i_waddr(wa),
            .i_wdata(wd));
        heliodor_sram_1r1w #(.DEPTH(DEPTH), .WIDTH(WIDTH)) u_dut (
            .clk, .i_re(re), .i_raddr(ra), .o_rdata(q_dut), .i_we(we), .i_waddr(wa),
            .i_wdata(wd));
    end else begin : g_wm
        ref_sram_1r1w_wm #(.DEPTH(DEPTH), .WIDTH(WIDTH), .UNIT(UNIT)) u_ref (
            .clk, .i_re(re), .i_raddr(ra), .o_rdata(q_ref), .i_we(we), .i_waddr(wa),
            .i_wdata(wd), .i_wmask(wm));
        heliodor_sram_1r1w_wm #(.DEPTH(DEPTH), .WIDTH(WIDTH), .UNIT(UNIT)) u_dut (
            .clk, .i_re(re), .i_raddr(ra), .o_rdata(q_dut), .i_we(we), .i_waddr(wa),
            .i_wdata(wd), .i_wmask(wm));
    end

    logic          col, a_en, b_en;
    logic [AW-1:0] a_addr, b_addr;
    if (UNIT == 0) begin : g_tap_plain
        assign col    = g_plain.u_dut.u_core.col;
        assign a_en   = g_plain.u_dut.u_core.u_ram.a_en;
        assign b_en   = g_plain.u_dut.u_core.u_ram.b_en;
        assign a_addr = AW'(g_plain.u_dut.u_core.u_ram.a_addr);
        assign b_addr = AW'(g_plain.u_dut.u_core.u_ram.b_addr);
    end else begin : g_tap_wm
        assign col    = g_wm.u_dut.u_core.col;
        assign a_en   = g_wm.u_dut.u_core.u_ram.a_en;
        assign b_en   = g_wm.u_dut.u_core.u_ram.b_en;
        assign a_addr = AW'(g_wm.u_dut.u_core.u_ram.a_addr);
        assign b_addr = AW'(g_wm.u_dut.u_core.u_ram.b_addr);
    end

    int  byp = 0;
    bit  armed = 1'b0;
    logic [AW-1:0] near;

    always @(negedge clk) begin
        if (armed && q_ref !== q_dut) begin
            $display("FAILED DEPTH %0d WIDTH %0d cycle %0d: ref %h dut %h",
                     DEPTH, WIDTH, cyc, q_ref, q_dut);
            $finish;
        end
        if (a_en && b_en && a_addr == b_addr) begin
            $display("FAILED DEPTH %0d WIDTH %0d cycle %0d: ports A and B on row %0d",
                     DEPTH, WIDTH, cyc, a_addr);
            $finish;
        end
        if (col) byp++;
        for (int k = 0; k < WIDTH; k++) wd[k] = 1'($urandom);
        wm = '1;
        if (cyc < DEPTH) begin
            we = 1'b1;
            wa = AW'(cyc);
            re = 1'b0;
            ra = '0;
        end else begin
            armed = cyc > DEPTH + 1;
            for (int k = 0; k < WM_W; k++) wm[k] = $urandom_range(0, 1) == 1;
            near  = AW'($urandom_range(0, 7));
            we    = $urandom_range(0, 1) == 1;
            wa    = ($urandom_range(0, 2) == 0) ? AW'($urandom_range(0, DEPTH - 1)) : near;
            re    = $urandom_range(0, 3) != 0;
            ra    = ($urandom_range(0, 2) == 0) ? AW'($urandom_range(0, DEPTH - 1)) : near;
        end
    end
endmodule
