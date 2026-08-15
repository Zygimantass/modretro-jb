`timescale 1ns/1ps

module cart_hold_tb;
    reg hclk = 1'b0;
    reg pclk = 1'b0;
    always #5 hclk = ~hclk;
    always #3 pclk = ~pclk;

    reg ce = 1'b1;
    reg ce_2x = 1'b1;
    reg gbreset = 1'b1;
    reg cpu_speed = 1'b0;
    reg cpu_halt = 1'b1;
    reg cpu_stop = 1'b0;
    reg DMA_on = 1'b0;
    reg hdma_active = 1'b0;
    reg enable = 1'b1;
    reg wr = 1'b1;
    reg rd = 1'b0;
    reg [15:0] a = 16'h2000;
    reg [7:0] CART_DOUT = 8'h5a;
    reg nCS = 1'b0;
    reg [2:0] TSTATEo = 3'd0;

    wire [15:0] CART_A;
    wire CART_CLK;
    wire CART_CS;
    tri [7:0] CART_D;
    wire CART_RD;
    wire CART_WR;
    wire CART_DATA_DIR_E;
    wire [7:0] CART_DIN_r1;

    cart dut(
        .hclk(hclk), .pclk(pclk), .ce(ce), .ce_2x(ce_2x),
        .gbreset(gbreset), .cpu_speed(cpu_speed), .cpu_halt(cpu_halt),
        .cpu_stop(cpu_stop), .DMA_on(DMA_on), .hdma_active(hdma_active),
        .enable(enable), .wr(wr), .rd(rd), .a(a),
        .CART_DOUT(CART_DOUT), .nCS(nCS), .TSTATEo(TSTATEo),
        .CART_A(CART_A), .CART_CLK(CART_CLK), .CART_CS(CART_CS),
        .CART_D(CART_D), .CART_RD(CART_RD), .CART_WR(CART_WR),
        .CART_DATA_DIR_E(CART_DATA_DIR_E), .CART_DIN_r1(CART_DIN_r1)
    );

    integer timeout;
    initial begin
        repeat (3) @(posedge hclk);
        gbreset = 1'b0;

        // Reach the active portion of a physical write transaction.
        timeout = 0;
        while (CART_WR !== 1'b0 && timeout < 40) begin
            @(posedge hclk);
            #1;
            timeout = timeout + 1;
        end
        if (CART_WR !== 1'b0 || CART_DATA_DIR_E !== 1'b0)
            $fatal(1, "physical write phase was not reached");

        // BEGIN hold deasserts enable.  Combinational pin gates immediately
        // release data/clock; the next hclk resets RD/WR/CS and phase state.
        @(negedge hclk);
        enable = 1'b0;
        #1;
        if (CART_DATA_DIR_E !== 1'b1 || CART_CLK !== 1'b0 ||
            CART_D !== 8'hzz)
            $fatal(1, "hold did not immediately release data/clock pins");
        @(posedge hclk);
        #1;
        if (CART_WR !== 1'b1 || CART_RD !== 1'b1 || CART_CS !== 1'b1)
            $fatal(1, "hold did not reset physical cart strobes");

        repeat (40) begin
            @(posedge hclk);
            #1;
            if (CART_WR !== 1'b1 || CART_RD !== 1'b1 || CART_CS !== 1'b1 ||
                CART_DATA_DIR_E !== 1'b1 || CART_CLK !== 1'b0)
                $fatal(1, "frozen write repeated while cart was held");
        end

        // ABORT release starts from the reset bus phase, not the interrupted
        // write state.  No low write strobe is allowed immediately on release.
        @(negedge hclk);
        enable = 1'b1;
        repeat (4) begin
            @(posedge hclk);
            #1;
            if (CART_WR !== 1'b1)
                $fatal(1, "write strobe resumed from interrupted phase");
        end

        $display("PASS: physical cart sequencer quiesces and resets mid-write");
        $finish;
    end
endmodule
